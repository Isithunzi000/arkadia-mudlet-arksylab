-- Loader for the optional native arksylab_kdf module (variant A of KDF).
-- Verification order before executing native code:
--   1. manifest.lua read from native/<platform>/ and parsed as safe literal data
--   2. manifest fields validated (file name without separators, sha256 format)
--   3. binary file size and SHA-256 verified against manifest
--   4. package.loadlib(fullPath, "luaopen_arksylab_kdf") and module table call
--   5. RFC 7914 self-test vector verified byte-for-byte
-- Any failure returns nil, reason (ASCII) so caller falls back to variant B.
local sha256 = require("arksylab.sha256")
local safedata = require("arksylab.safedata")

local M = {}

local SELF_TEST_EXPECTED = "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b3731622eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640"

local function toHex(s)
  if type(s) ~= "string" then return nil end
  local out = {}
  for i = 1, #s do out[i] = string.format("%02x", string.byte(s, i)) end
  return table.concat(out)
end

local function defaultReadFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

function M.detectPlatform(ioOpen, isWindows)
  if isWindows == nil then
    isWindows = (os.getenv("OS") == "Windows_NT") or (package.cpath or ""):find("%.dll") ~= nil
  end
  if isWindows then return "windows" end
  local openFn = ioOpen or io.open
  local f = openFn("/System/Library/CoreServices/SystemVersion.plist", "rb")
  if f then
    if type(f) == "table" or type(f) == "userdata" then pcall(f.close, f) end
    return "macos"
  end
  return "linux"
end

local function validFileName(name)
  if type(name) ~= "string" or name == "" then return false end
  if not name:match("^[%w_%.%-]+$") then return false end
  if name:find("%.%.", 1, true) then return false end
  return true
end

function M.load(opts)
  opts = opts or {}
  local baseDir = opts.baseDir
  if type(baseDir) ~= "string" or baseDir == "" then
    return nil, "native baseDir required"
  end
  baseDir = baseDir:gsub("[/\\]+$", "")
  local platform = opts.platform or M.detectPlatform(opts.ioOpen, opts.isWindows)
  if platform ~= "linux" and platform ~= "macos" and platform ~= "windows" then
    return nil, "unsupported platform name"
  end
  local dir = baseDir .. "/" .. platform
  local readFile = opts.readFile or defaultReadFile

  local manifestText = readFile(dir .. "/manifest.lua")
  if type(manifestText) ~= "string" then
    return nil, "manifest missing"
  end
  local manifest = safedata.loadDataText(manifestText)
  if type(manifest) ~= "table" then
    return nil, "manifest invalid"
  end
  if type(manifest.sha256) ~= "string" or #manifest.sha256 ~= 64 or not manifest.sha256:match("^%x+$") then
    return nil, "manifest sha256 invalid"
  end
  if type(manifest.file) ~= "string" or not validFileName(manifest.file) then
    return nil, "manifest file name invalid"
  end

  local libPath = dir .. "/" .. manifest.file
  local libBytes = readFile(libPath)
  if type(libBytes) ~= "string" then
    return nil, "native binary missing"
  end
  if manifest.size ~= nil and manifest.size ~= #libBytes then
    return nil, "size mismatch"
  end
  if sha256.hashHex(libBytes) ~= manifest.sha256:lower() then
    return nil, "sha256 mismatch"
  end

  local loadlibFn = opts.loadlib or package.loadlib
  local okL, loader = pcall(loadlibFn, libPath, "luaopen_arksylab_kdf")
  if not okL or type(loader) ~= "function" then
    return nil, "loadlib failed"
  end
  local okOpen, mod = pcall(loader)
  if not okOpen or type(mod) ~= "table" then
    return nil, "module open failed"
  end
  if type(mod.scrypt) ~= "function" or type(mod.random_bytes) ~= "function"
      or type(mod.atomic_write) ~= "function" or type(mod.mkdir) ~= "function" then
    return nil, "module interface incomplete"
  end

  local okTest, testOut = pcall(mod.scrypt, "password", "NaCl", 1024, 8, 16, 64)
  if not okTest or toHex(testOut) ~= SELF_TEST_EXPECTED then
    return nil, "self-test failed"
  end
  return mod
end

return M
