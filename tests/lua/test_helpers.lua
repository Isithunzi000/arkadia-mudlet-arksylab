-- Shared pure-Lua test helpers (assertions, deterministic RNG, native scrypt cache).
local M = {}

local floor = math.floor
local char = string.char

function M.eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " (" .. type(b) .. "), got " .. tostring(a) .. " (" .. type(a) .. ")")
end

local function deepEqInner(a, b, seen)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if seen[a] and seen[a] == b then return true end
  seen[a] = b
  for k, va in pairs(a) do
    if not deepEqInner(va, b[k], seen) then return false end
  end
  for k, vb in pairs(b) do
    if not deepEqInner(vb, a[k], seen) then return false end
  end
  return true
end

function M.deepEquals(a, b)
  return deepEqInner(a, b, {})
end

function M.deepEq(a, b, msg)
  if not deepEqInner(a, b, {}) then
    error((msg or "deepEq") .. ": tables differ", 2)
  end
  return true
end

function M.assertThrows(fn, pattern, msg)
  local ok, err = pcall(fn)
  if ok then
    error((msg or "assertThrows") .. ": expected function to raise an error, but it succeeded", 2)
  end
  if pattern ~= nil then
    local s = tostring(err)
    if not s:match(pattern) then
      error((msg or "assertThrows") .. ": error '" .. s .. "' does not match pattern '" .. pattern .. "'", 2)
    end
  end
end

function M.freezeTable(t)
  for k, v in pairs(t) do
    if type(v) == "table" then t[k] = M.freezeTable(v) end
  end
  local backing = t
  return setmetatable({}, {
    __index = backing,
    __newindex = function() error("attempt to modify frozen table", 2) end,
    __metatable = "frozen",
  })
end

function M.shallowCopy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

function M.countFields(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

function M.hexToBin(h)
  assert(type(h) == "string" and #h % 2 == 0, "hexToBin: bad hex length")
  local out = {}
  for i = 1, #h, 2 do
    out[#out + 1] = char(tonumber(h:sub(i, i + 1), 16))
  end
  return table.concat(out)
end

function M.binToHex(b)
  assert(type(b) == "string", "binToHex: expected string")
  local out = {}
  for i = 1, #b do
    out[i] = string.format("%02x", string.byte(b, i))
  end
  return table.concat(out)
end

local XT = {}
for i = 0, 255 do
  for j = 0, 255 do
    local r, a, b, p = 0, i, j, 1
    for _ = 1, 8 do
      local abit, bbit = a % 2, b % 2
      if abit ~= bbit then r = r + p end
      a = (a - abit) / 2
      b = (b - bbit) / 2
      p = p * 2
    end
    XT[i * 256 + j + 1] = r
  end
end

local function bxor32(a, b)
  local a0, a1, a2, a3 = a % 256, floor(a / 256) % 256, floor(a / 65536) % 256, floor(a / 16777216) % 256
  local b0, b1, b2, b3 = b % 256, floor(b / 256) % 256, floor(b / 65536) % 256, floor(b / 16777216) % 256
  return XT[a3 * 256 + b3 + 1] * 16777216 + XT[a2 * 256 + b2 + 1] * 65536 + XT[a1 * 256 + b1 + 1] * 256 + XT[a0 * 256 + b0 + 1]
end

function M.bxor32(a, b)
  return bxor32(a, b)
end

-- Same xorshift32 stream as arksylab-js rngSeq(seed).
function M.rngSeq(seed)
  local s = (seed or 1) % 4294967296
  return function(n)
    local out = {}
    for i = 1, n do
      s = bxor32(s, (s * 8192) % 4294967296)
      s = bxor32(s, floor(s / 131072))
      s = bxor32(s, (s * 32) % 4294967296)
      out[i] = char(s % 256)
    end
    return table.concat(out)
  end
end

function M.testRoot()
  return rawget(_G, "ARKSYLAB_TEST_ROOT") or "."
end

function M.readFileBytes(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local data = f:read("*a")
  f:close()
  return data
end

function M.readJson(path)
  local json = require("json_helper")
  local raw = M.readFileBytes(path)
  assert(raw ~= nil, "cannot read JSON file: " .. tostring(path))
  local val, err = json.decode(raw)
  assert(val ~= nil, "cannot decode JSON file " .. tostring(path) .. ": " .. tostring(err))
  return val
end

local nativeMod = nil
local nativeErr = nil
local keyCache = {}

-- Memoized scrypt derivation via the verified native C module (test-only speedup;
-- the synchronous pure-Lua N=32768 derivation is intentionally never used here).
function M.deriveKeyNative(passphrase)
  assert(type(passphrase) == "string", "passphrase must be a string")
  if keyCache[passphrase] ~= nil then return keyCache[passphrase] end
  if nativeMod == nil then
    local nl = require("arksylab.native_loader")
    local m, err = nl.load({ baseDir = M.testRoot() .. "/build/native" })
    assert(m ~= nil, "native module required for test key derivation: " .. tostring(err))
    nativeMod = m
  end
  local kp = require("arksylab.gen_data").kdf
  local key, err = nativeMod.scrypt(passphrase, kp.salt, kp.N, kp.r, kp.p, kp.dkLen)
  assert(key ~= nil and #key == kp.dkLen, "native scrypt failed: " .. tostring(err))
  keyCache[passphrase] = key
  return key
end

function M.nativeModule()
  if nativeMod == nil then
    local nl = require("arksylab.native_loader")
    local m, err = nl.load({ baseDir = M.testRoot() .. "/build/native" })
    assert(m ~= nil, "native module required: " .. tostring(err))
    nativeMod = m
  end
  return nativeMod
end

-- Deterministic virtual clock compatible with JS test clock API (dot calls).
function M.makeClock()
  local nextId = 1
  local now = 0
  local timers = {}
  local clock = {}
  function clock.setTimeout(fn, ms)
    local id = nextId
    nextId = nextId + 1
    timers[id] = { fn = fn, due = now + ms, order = id }
    return id
  end
  function clock.clearTimeout(id)
    if id ~= nil then timers[id] = nil end
  end
  function clock.advance(ms)
    local target = now + ms
    for _ = 1, 10000 do
      local bestId, best = nil, nil
      for id, tm in pairs(timers) do
        if tm.due <= target and (not best or tm.due < best.due or (tm.due == best.due and id < bestId)) then
          bestId, best = id, tm
        end
      end
      if not best then break end
      timers[bestId] = nil
      now = best.due
      best.fn()
    end
    now = target
  end
  function clock.activeCount()
    local n = 0
    for _ in pairs(timers) do n = n + 1 end
    return n
  end
  function clock.now() return now end
  return clock
end

-- Simple in-memory colon store (get/set/remove) like Etap 0 MemStore.
function M.makeMemStore(initial)
  local data = {}
  for k, v in pairs(initial or {}) do data[k] = v end
  local store = { data = data, writes = {}, memoryOnly = true }
  function store:get(k) return self.data[k] end
  function store:set(k, v) self.data[k] = v; self.writes[#self.writes + 1] = { key = k, value = v } end
  function store:remove(k) self.data[k] = nil; self.writes[#self.writes + 1] = { key = k, removed = true } end
  function store:update(fn) fn(self.data); self.writes[#self.writes + 1] = { update = true } end
  return store
end

function M.assertAsciiText(s, label)
  assert(type(s) == 'string', (label or 'text') .. ' must be a string')
  for i = 1, #s do
    local b = string.byte(s, i)
    assert(b >= 32 and b <= 126, (label or 'text') .. ' has non-ASCII or control byte ' .. b .. ' at ' .. i)
  end
end

return M
