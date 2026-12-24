-- Per-character passphrase + derived key store.
-- After first derivation the 32-byte key is saved in the store next to the
-- passphrase together with kdfTag. On session reload (load()) a valid saved key
-- is loaded into RAM with ZERO scrypt derivations. getKey() never derives.
local genData = require("arksylab.gen_data")
local kdfMod = require("arksylab.kdf")

local M = {}

local Ring = {}
Ring.__index = Ring

function M.new(opts)
  opts = opts or {}
  assert(opts.store ~= nil, "store required")
  local kdf = opts.kdf or kdfMod.new(opts.kdfOpts)
  local kdfTag = opts.kdfTag or (genData.kdf and genData.kdf.tag)
  assert(type(kdfTag) == "string" and kdfTag ~= "", "kdfTag required")
  return setmetatable({
    store = opts.store,
    kdf = kdf,
    kdfTag = kdfTag,
    keyCache = nil,
    passCache = nil,
    opSeq = 0,
    closed = false,
  }, Ring)
end

function Ring:getKey()
  return self.keyCache
end

function Ring:getPassphrase()
  return self.passCache
end

function Ring:hasPassphrase()
  return type(self.passCache) == "string" and self.passCache ~= ""
end

function Ring:canEncryptNow()
  return self.keyCache ~= nil and self.kdf:hasCsprng()
end

function Ring:isDeriving()
  return (not self.closed) and self.keyCache == nil and self.kdf:isBusy() == true
end

function Ring:_deriveAndStore(pass, onDone)
  self.opSeq = self.opSeq + 1
  local myOp = self.opSeq
  local kdfTag = self.kdfTag
  local store = self.store
  self.keyCache = nil

  return self.kdf:derive(pass, function(key, err)
    if self.closed or myOp ~= self.opSeq then return end
    if type(key) == "string" and #key == 32 then
      self.keyCache = key
      store:update(function(d) d.derivedKey = key; d.kdfTag = kdfTag end)
      if onDone then onDone(true) end
    else
      self.keyCache = nil
      if onDone then onDone(false, err or "derive failed") end
    end
  end)
end

-- Load passphrase and key from store. Returns true immediately when a valid key
-- was loaded without KDF; false otherwise (and may finish asynchronously via onDone).
function Ring:load(onDone)
  if self.closed then
    if onDone then onDone(false, "closed") end
    return false
  end
  self.keyCache = nil
  local pass = self.store:get("passphrase")
  self.passCache = (type(pass) == "string" and pass ~= "") and pass or nil
  if not self.passCache then
    if onDone then onDone(false) end
    return false
  end

  local savedKey = self.store:get("derivedKey")
  local savedTag = self.store:get("kdfTag")
  if type(savedKey) == "string" and #savedKey == 32 and savedTag == self.kdfTag then
    self.keyCache = savedKey
    if onDone then onDone(true, "cached") end
    return true
  end

  -- Passphrase present but key missing/stale: compute once in background and cache it.
  local okStart, why = self:_deriveAndStore(self.passCache, onDone)
  if okStart == nil then
    if onDone then onDone(false, why) end
  end
  return false
end

-- Empty passphrase clears; non-empty string saves passphrase (invalidating old key)
-- and derives a fresh key once, persisting it alongside the passphrase.
function Ring:setPassphrase(text, onDone)
  if self.closed then
    if onDone then onDone(false, "closed") end
    return false
  end
  if type(text) ~= "string" then
    if onDone then onDone(false, "passphrase must be string") end
    return false
  end
  if text == "" then
    self:clear()
    if onDone then onDone(true, "cleared") end
    return true
  end

  if self.keyCache ~= nil and self.passCache == text then
    if onDone then onDone(true, "cached") end
    return true
  end

  self.opSeq = self.opSeq + 1
  self.keyCache = nil
  self.passCache = text
  self.store:update(function(d) d.passphrase = text; d.derivedKey = nil; d.kdfTag = self.kdfTag end)
  self.kdf:cancel()

  local okStart, why = self:_deriveAndStore(text, onDone)
  if okStart == nil then
    if onDone then onDone(false, why) end
  end
  return okStart == true
end

-- Drop derived key from RAM and disk while keeping the passphrase.
function Ring:wipeKey()
  self.opSeq = self.opSeq + 1
  self.keyCache = nil
  self.kdf:cancel()
  self.store:remove("derivedKey")
end

-- Full reset of passphrase and key.
function Ring:clear()
  self.opSeq = self.opSeq + 1
  self.keyCache = nil
  self.passCache = nil
  self.kdf:cancel()
  self.store:update(function(d) d.derivedKey = nil; d.passphrase = nil; d.kdfTag = nil end)
end

-- Close session for this character: stop pending KDF work and drop RAM secrets.
-- Persisted files (including the saved key) are intentionally left on disk.
function Ring:close()
  self.opSeq = self.opSeq + 1
  self.closed = true
  self.keyCache = nil
  self.passCache = nil
  self.kdf:cancel()
end

return M
