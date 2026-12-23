-- Per-character local file store using safe literal serialization (safedata).
-- Files are named arksylab_<name>.lua directly inside an existing directory
-- (e.g. the Mudlet profile home directory), so no directory creation is needed.
-- For unknown character id (nil or non-positive), use openMemory (RAM only).
local safedata = require("arksylab.safedata")

local M = {}

local FileStore = {}
FileStore.__index = FileStore

local MemStore = {}
MemStore.__index = MemStore

local function readWhole(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  if type(data) ~= "string" then return nil end
  return data
end

local function writeViaRename(path, content)
  local tmp = path .. ".tmp"
  local f, openErr = io.open(tmp, "wb")
  if not f then return false, "open failed" end
  local okWrite, writeErr = f:write(content)
  f:close()
  if not okWrite then
    os.remove(tmp)
    return false, "write failed"
  end
  if os.rename(tmp, path) then
    return true
  end
  -- Windows C rename() does not replace an existing destination file.
  os.remove(path)
  if os.rename(tmp, path) then
    return true
  end
  os.remove(tmp)
  return false, "rename failed"
end

local function writeAtomic(self, content)
  if self.native and type(self.native.atomic_write) == "function" then
    local okCall, ok, err = pcall(self.native.atomic_write, self.path, content)
    if okCall and ok == true then return true end
    return false, (type(err) == "string" and err) or "native atomic_write failed"
  end
  return writeViaRename(self.path, content)
end

local function ensureLoaded(self)
  if self.loaded then return end
  self.loaded = true
  self.data = {}
  local raw = readWhole(self.path)
  if raw ~= nil then
    local t = safedata.loadDataText(raw)
    if type(t) == "table" then self.data = t end
  end
end

function FileStore:get(key)
  if type(key) ~= "string" or key == "" then return nil end
  ensureLoaded(self)
  return self.data[key]
end

local function persistData(self)
  local s, serr = safedata.serialize(self.data)
  if not s then return false, serr end
  return writeAtomic(self, s)
end

function FileStore:set(key, value)
  if type(key) ~= "string" or key == "" then return false, "invalid key" end
  if value == nil then return self:remove(key) end
  ensureLoaded(self)
  local old = self.data[key]
  self.data[key] = value
  local ok, err = persistData(self)
  if not ok then self.data[key] = old end
  return ok, err
end

function FileStore:remove(key)
  if type(key) ~= "string" or key == "" then return false, "invalid key" end
  ensureLoaded(self)
  local old = self.data[key]
  self.data[key] = nil
  if next(self.data) == nil then
    os.remove(self.path)
    return true
  end
  local ok, err = persistData(self)
  if not ok then self.data[key] = old end
  return ok, err
end

function FileStore:update(fn)
  assert(type(fn) == "function", "update expects function")
  ensureLoaded(self)
  fn(self.data)
  if next(self.data) == nil then
    os.remove(self.path)
    return true
  end
  return persistData(self)
end

function FileStore:reloadFromDisk()
  self.loaded = false
  self.data = {}
  ensureLoaded(self)
end

function M.open(opts)
  assert(type(opts) == "table" and type(opts.dir) == "string" and opts.dir ~= "", "store dir required")
  local name = opts.name
  assert(type(name) == "string" and name:match("^[%w_%-]+$") ~= nil, "invalid store file name")
  local dir = opts.dir:gsub("[/\\]+$", "")
  return setmetatable({
    dir = dir,
    path = dir .. "/arksylab_" .. name .. ".lua",
    native = opts.native,
    loaded = false,
    data = nil,
  }, FileStore)
end

function M.openMemory()
  return setmetatable({ data = {}, memoryOnly = true }, MemStore)
end

function MemStore:get(key)
  return self.data[key]
end

function MemStore:set(key, value)
  self.data[key] = value
  return true
end

function MemStore:remove(key)
  self.data[key] = nil
  return true
end

function MemStore:update(fn)
  fn(self.data)
  return true
end

function M.forCharacter(opts, charId)
  if type(charId) == "number" and charId > 0 and charId % 1 == 0 and charId < 2 ^ 53 then
    local o = {}
    for k, v in pairs(opts or {}) do o[k] = v end
    o.name = "char_" .. string.format("%d", charId)
    return M.open(o)
  end
  return M.openMemory()
end

return M
