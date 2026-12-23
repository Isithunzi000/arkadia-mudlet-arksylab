local native_loader = require("arksylab.native_loader")
local safedata = require("arksylab.safedata")

local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

local function toHex(s)
  local out = {}
  for i = 1, #s do out[i] = string.format("%02x", string.byte(s, i)) end
  return table.concat(out)
end

local function testRoot()
  local root = rawget(_G, "ARKSYLAB_TEST_ROOT") or "."
  return root
end

local function loadReal()
  local m, err = native_loader.load({ baseDir = testRoot() .. "/build/native" })
  assert(m ~= nil, "native module should load: " .. tostring(err))
  return m
end

local function makeDir(mod, path)
  -- Create parent chain using '/' segments; Windows C layer normalizes to backslashes.
  local parts = {}
  local acc = ""
  for seg in path:gmatch("[^/]+") do
    if path:sub(1, 1) == "/" and acc == "" then acc = "/" end
    acc = acc .. seg
    mod.mkdir(acc)
    acc = acc .. "/"
  end
end

return {
  { name = "native_loader loads verified module from build/native", fn = function()
    local m = loadReal()
    eq(type(m.scrypt), "function")
    eq(type(m.random_bytes), "function")
    eq(type(m.atomic_write), "function")
    eq(type(m.mkdir), "function")
  end },

  { name = "native scrypt matches RFC 7914 vectors and pinned deriveKey vector", fn = function()
    local m = loadReal()
    local k1 = m.scrypt("password", "NaCl", 1024, 8, 16, 64)
    eq(toHex(k1), "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b3731622eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640")

    local k2 = m.scrypt("", "", 16, 1, 1, 64)
    eq(toHex(k2), "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")

    local k3 = m.scrypt("vector-passphrase", "arksylab-js:v1-scrypt-salt", 32768, 8, 1, 32)
    eq(#k3, 32)
    eq(toHex(k3), "70fd1551a5c5c2493bf9d030c38e8dd45530443ddc8b12c7c033d63b91a7e367")
  end },

  { name = "native scrypt rejects invalid params with nil and message without crash", fn = function()
    local m = loadReal()
    local bad = {
      { "p", "s", 0, 8, 1, 32 },
      { "p", "s", 1, 8, 1, 32 },
      { "p", "s", 17, 8, 1, 32 },
      { "p", "s", 32768, 0, 1, 32 },
      { "p", "s", 32768, 8, 0, 32 },
      { "p", "s", 32768, 8, 1, 0 },
      { "p", "s", 32768, 8, 1, 5000 },
      { "p", "s", 16777216, 8, 1, 32 },
      { "p", "s", 32768, 512, 1, 32 },
    }
    for _, args in ipairs(bad) do
      local okCall, out, err = pcall(m.scrypt, args[1], args[2], args[3], args[4], args[5], args[6])
      eq(okCall, true, "scrypt value rejection should not throw")
      eq(out, nil, "invalid params must return nil")
      eq(type(err), "string")
    end
  end },

  { name = "random_bytes returns exact lengths and unique nonces", fn = function()
    local m = loadReal()
    eq(#m.random_bytes(0), 0)
    eq(#m.random_bytes(1), 1)
    eq(#m.random_bytes(64), 64)
    local seen = {}
    local nonzeroSeen = false
    for i = 1, 2000 do
      local b = m.random_bytes(12)
      assert(type(b) == "string" and #b == 12)
      local h = toHex(b)
      eq(seen[h], nil, "duplicate nonce observed")
      seen[h] = true
      if b ~= string.rep("\0", 12) then nonzeroSeen = true end
    end
    eq(nonzeroSeen, true)
    assert(m.random_bytes(-1) == nil)
    assert(m.random_bytes(2000000) == nil)
  end },

  { name = "atomic_write and mkdir write exact binary content and clean up temp files", fn = function(stub)
    local m = loadReal()
    local dir = stub.state.home .. "/store"
    makeDir(m, dir)
    local path = dir .. "/char_123.bin"
    local content1 = string.char(0, 1, 10, 13, 255) .. "first"
    assert(m.atomic_write(path, content1) == true)
    local f1 = io.open(path, "rb")
    eq(f1:read("*a"), content1)
    f1:close()

    local content2 = "second version"
    assert(m.atomic_write(path, content2) == true)
    local f2 = io.open(path, "rb")
    eq(f2:read("*a"), content2)
    f2:close()
    eq(io.open(path .. ".tmp", "rb"), nil, "temp file cleaned after rename")

    local outNil, err = m.atomic_write(stub.state.home .. "/no_such_dir/file.bin", "x")
    eq(outNil, nil)
    eq(type(err), "string")
  end },

  { name = "detectPlatform branches via injection", fn = function()
    eq(native_loader.detectPlatform(nil, true), "windows")
    local fakeHandle = { close = function() return true end }
    local fakeOpen = function(path) if path:find("SystemVersion", 1, true) then return fakeHandle end return nil end
    eq(native_loader.detectPlatform(fakeOpen, false), "macos")
    eq(native_loader.detectPlatform(function() return nil end, false), "linux")
  end },

  { name = "loader rejects missing, corrupt or traversal manifests before loadlib", fn = function(stub)
    local m = loadReal()
    local spyCalls = 0
    local function spyLoadlib()
      spyCalls = spyCalls + 1
      return nil, "should not be called"
    end

    local missingBase = stub.state.home .. "/no_native_here"
    local r1, e1 = native_loader.load({ baseDir = missingBase, platform = "linux", loadlib = spyLoadlib })
    eq(r1, nil)
    eq(e1, "manifest missing")

    -- Corrupt binary: copy manifest but truncate library bytes in isolated dir.
    local realDir = testRoot() .. "/build/native/" .. native_loader.detectPlatform(nil)
    local mf = assert(io.open(realDir .. "/manifest.lua", "rb"))
    local manText = mf:read("*a")
    mf:close()
    local man = safedata.loadDataText(manText)
    local bf = assert(io.open(realDir .. "/" .. man.file, "rb"))
    local binBytes = bf:read("*a")
    bf:close()

    local tmpBase = stub.state.home .. "/tampered"
    makeDir(m, tmpBase)
    local platDir = tmpBase .. "/linux"
    assert(m.mkdir(platDir) == true)
    assert(m.atomic_write(platDir .. "/manifest.lua", manText) == true)
    assert(m.atomic_write(platDir .. "/" .. man.file, binBytes:sub(1, math.floor(#binBytes / 2))) == true)

    local r2, e2 = native_loader.load({ baseDir = tmpBase, platform = "linux", loadlib = spyLoadlib })
    eq(r2, nil)
    eq(e2, "size mismatch")
    eq(spyCalls, 0, "tampered library loadlib never called")

    -- Without size check it must still fail sha256.
    local manNoSize = { abi = "lua5.1", file = man.file, sha256 = man.sha256, version = "1.0.0" }
    assert(m.atomic_write(platDir .. "/manifest.lua", safedata.serialize(manNoSize)) == true)
    local r2b, e2b = native_loader.load({ baseDir = tmpBase, platform = "linux", loadlib = spyLoadlib })
    eq(r2b, nil)
    eq(e2b, "sha256 mismatch")
    eq(spyCalls, 0)

    -- Traversal file name in manifest.
    local manTrav = { sha256 = man.sha256, file = "../evil.so" }
    assert(m.atomic_write(platDir .. "/manifest.lua", safedata.serialize(manTrav)) == true)
    local r3, e3 = native_loader.load({ baseDir = tmpBase, platform = "linux", loadlib = spyLoadlib })
    eq(r3, nil)
    assert(type(e3) == "string")
    eq(spyCalls, 0, "traversal rejected before loadlib")
  end },

  { name = "loader handles loadlib errors, throwing loaders and failing self-test", fn = function()
    local m, e = native_loader.load({
      baseDir = testRoot() .. "/build/native",
      loadlib = function() error("dlopen exploded") end,
    })
    eq(m, nil)
    eq(type(e), "string")

    local m2 = native_loader.load({
      baseDir = testRoot() .. "/build/native",
      loadlib = function() return function() error("bad module open") end end,
    })
    eq(m2, nil)

    local fakeMod = {
      scrypt = function() return "wrong-output" end,
      random_bytes = function() return string.rep("\0", 12) end,
      atomic_write = function() return true end,
      mkdir = function() return true end,
    }
    local m3, e3 = native_loader.load({
      baseDir = testRoot() .. "/build/native",
      loadlib = function() return function() return fakeMod end end,
    })
    eq(m3, nil)
    eq(e3, "self-test failed")
  end },
}
