-- Key derivation manager: variant A (verified native module) with automatic
-- fallback to variant B (pure-Lua scrypt in bounded timer slices via tempTimer(0)).
-- Also provides CSPRNG randomBytes (native OS RNG, then /dev/urandom), no pseudo-random math calls.
local genData = require("arksylab.gen_data")
local scryptLua = require("arksylab.scrypt_lua")

local M = {}

local Manager = {}
Manager.__index = Manager

function M.new(opts)
  opts = opts or {}
  local native = opts.native
  if native ~= nil and (type(native) ~= "table" or type(native.scrypt) ~= "function") then
    native = nil
  end
  local timers = opts.timers
  if not timers then
    assert(type(tempTimer) == "function" and type(killTimer) == "function", "timer functions required")
    timers = {
      set = function(sec, fn) return tempTimer(sec, fn) end,
      kill = function(id) return killTimer(id) end,
    }
  end
  local kd = genData.kdf
  local params = opts.params or {
    salt = kd.salt, N = kd.N, r = kd.r, p = kd.p, dkLen = kd.dkLen,
  }
  local self = setmetatable({
    native = native,
    nativeUsable = native ~= nil,
    timers = timers,
    params = params,
    sliceOpts = opts.sliceOpts,
    urandomPath = opts.urandomPath or "/dev/urandom",
    ioOpen = opts.ioOpen or io.open,
    generation = 0,
    timerId = nil,
    activeTask = nil,
    closed = false,
  }, Manager)
  return self
end

function Manager:modeLabel()
  if self.nativeUsable and self.native then return "native" end
  return "fallback_b"
end

function Manager:isBusy()
  return not self.closed and self.activeTask ~= nil
end

function Manager:cancel()
  self.generation = self.generation + 1
  if self.timerId ~= nil then
    pcall(self.timers.kill, self.timerId)
    self.timerId = nil
  end
  if self.activeTask then
    self.activeTask:cancel()
    self.activeTask = nil
  end
end

-- onDone(keyOrNil, errOrNil): called synchronously for native path, asynchronously
-- (from timer slices) for fallback B. Never called for cancelled stale requests.
function Manager:derive(passphrase, onDone)
  assert(type(onDone) == "function", "onDone callback required")
  if self.closed then return nil, "closed" end
  if type(passphrase) ~= "string" then return nil, "passphrase must be string" end

  self:cancel()
  local myGen = self.generation
  local params = self.params

  if self.nativeUsable and self.native then
    local ok, key = pcall(self.native.scrypt, passphrase, params.salt, params.N, params.r, params.p, params.dkLen)
    if ok and type(key) == "string" and #key == params.dkLen then
      onDone(key)
      return true, "native"
    end
    -- Runtime native failure: disable native for this manager and fall back to B.
    self.nativeUsable = false
  end

  local okCreate, task = pcall(scryptLua.create, passphrase, params.salt, params, self.sliceOpts)
  if not okCreate or not task then
    return nil, "invalid scrypt parameters"
  end
  self.activeTask = task

  local function step()
    if self.closed or myGen ~= self.generation then
      return
    end
    self.timerId = nil
    local okRun, done, key = pcall(task.slice, task)
    if myGen ~= self.generation or self.closed then
      return
    end
    if not okRun then
      task:cancel()
      self.activeTask = nil
      onDone(nil, "kdf task error")
      return
    end
    if done then
      self.activeTask = nil
      onDone(key)
    else
      self.timerId = self.timers.set(0, step)
    end
  end

  self.timerId = self.timers.set(0, step)
  return true, "fallback_b"
end

function Manager:randomBytes(n)
  if type(n) ~= "number" or n < 0 or n % 1 ~= 0 or n > 1048576 then
    return nil, "invalid random byte count"
  end
  if n == 0 then return "" end

  if self.nativeUsable and self.native and type(self.native.random_bytes) == "function" then
    local ok, bytes = pcall(self.native.random_bytes, n)
    if ok and type(bytes) == "string" and #bytes == n then
      return bytes
    end
  end

  local f = self.ioOpen(self.urandomPath, "rb")
  if not f then
    return nil, "csprng unavailable"
  end
  local data = f:read(n)
  f:close()
  if type(data) == "string" and #data == n then
    return data
  end
  return nil, "csprng unavailable"
end

function Manager:randomNonce12()
  return self:randomBytes(12)
end

function Manager:hasCsprng()
  local b = self:randomBytes(16)
  return b ~= nil and #b == 16
end

function Manager:teardown()
  self:cancel()
  self.closed = true
  self.native = nil
end

return M
