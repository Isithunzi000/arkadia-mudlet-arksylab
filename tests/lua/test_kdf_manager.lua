local kdfMod = require("arksylab.kdf")
local native_loader = require("arksylab.native_loader")
local scryptLua = require("arksylab.scrypt_lua")

local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

local function hex(s)
  return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local function rootDir()
  return rawget(_G, "ARKSYLAB_TEST_ROOT") or "."
end

local function makeQueue()
  local q = {}
  local byId = {}
  local nextId = 1
  local maxLive = 0
  local timers = {
    set = function(sec, fn)
      assert(sec == 0, "kdf slice timers must use 0 second delay")
      local id = nextId
      nextId = nextId + 1
      q[#q + 1] = { id = id, fn = fn }
      byId[id] = true
      local live = 0
      for _ in pairs(byId) do live = live + 1 end
      if live > maxLive then maxLive = live end
      return id
    end,
    kill = function(id)
      if byId[id] then byId[id] = nil return true end
      return false
    end,
  }
  local function pending()
    local n = 0
    for _ in pairs(byId) do n = n + 1 end
    return n
  end
  local function popOne()
    while #q > 0 do
      local item = table.remove(q, 1)
      if byId[item.id] then
        byId[item.id] = nil
        return item
      end
    end
    return nil
  end
  local function drain(maxSteps)
    maxSteps = maxSteps or 300000
    local steps = 0
    while next(byId) ~= nil do
      steps = steps + 1
      assert(steps <= maxSteps, "queue failed to drain")
      local item = popOne()
      if item then item.fn() end
    end
    return steps
  end
  return timers, pending, drain, popOne, function() return maxLive end
end

local SMALL_PARAMS = { salt = "unit-test-salt", N = 128, r = 2, p = 2, dkLen = 32 }

return {
  { name = "variant A native derives synchronously with zero timers", fn = function(stub)
    local native = assert(native_loader.load({ baseDir = rootDir() .. "/build/native" }))
    local kdf = kdfMod.new({ native = native })
    local gotKey, calls = nil, 0
    local ok, mode = kdf:derive("vector-passphrase", function(k, err)
      calls = calls + 1
      gotKey = k
      assert(err == nil)
    end)
    eq(ok, true)
    eq(mode, "native")
    eq(calls, 1, "native callback synchronous")
    eq(type(gotKey), "string")
    eq(hex(gotKey), "70fd1551a5c5c2493bf9d030c38e8dd45530443ddc8b12c7c033d63b91a7e367")
    eq(stub.pendingTimerCount(), 0, "native path creates no timers")
    kdf:teardown()
  end },

  { name = "native runtime failure falls back to B and disables broken native", fn = function()
    local nativeCalls = 0
    local fakeNative = {
      scrypt = function() nativeCalls = nativeCalls + 1 error("native exploded") end,
      random_bytes = function() return nil end,
    }
    local timers, pending, drain = makeQueue()
    local kdf = kdfMod.new({ native = fakeNative, timers = timers, params = SMALL_PARAMS, sliceOpts = { romixIters = 4 } })
    local expected = scryptLua.scryptSync("test pass", SMALL_PARAMS.salt, SMALL_PARAMS)
    for attempt = 1, 2 do
      local got, cbCount
      local ok, mode = kdf:derive("test pass", function(k, err) got = k; cbCount = (cbCount or 0) + 1 end)
      eq(ok, true)
      eq(mode, "fallback_b", "must fall back after native failure")
      assert(cbCount == nil, "fallback B callback must be async (not before timers run)")
      eq(pending(), 1)
      drain()
      eq(cbCount, 1)
      eq(got, expected)
      eq(pending(), 0)
    end
    eq(nativeCalls, 1, "broken native not retried on subsequent derivations")
    kdf:teardown()
  end },

  { name = "fallback B runs one slice per timer and returns async key identical to sync", fn = function()
    local timers, pending, drain, popOne = makeQueue()
    local kdf = kdfMod.new({ native = nil, timers = timers, params = SMALL_PARAMS, sliceOpts = { romixIters = 2, pbBlocks = 2 } })
    local expected = scryptLua.scryptSync("passphrase B", SMALL_PARAMS.salt, SMALL_PARAMS)
    local got, calls = nil, 0
    local ok, mode = kdf:derive("passphrase B", function(k) got = k; calls = calls + 1 end)
    eq(ok, true)
    eq(mode, "fallback_b")
    eq(calls, 0)
    eq(pending(), 1)

    -- Each single timer tick executes one slice and schedules at most one successor.
    local steps = 0
    while pending() > 0 do
      local beforeCalls = calls
      local item = popOne()
      assert(item ~= nil)
      item.fn()
      steps = steps + 1
      assert(pending() <= 1, "timer fan-out exceeded 1 timer")
      if calls > beforeCalls then break end
      assert(steps < 50000)
    end
    eq(pending(), 0)
    eq(calls, 1)
    assert(steps > 100, "small slice budget must cause many separate timer callbacks: " .. tostring(steps))
    eq(got, expected)
    kdf:teardown()
  end },

  { name = "generation guard: superseding derive cancels old slices and timer", fn = function()
    local timers, pending, drain, popOne, maxLiveFn = makeQueue()
    local kdf = kdfMod.new({ native = nil, timers = timers, params = SMALL_PARAMS, sliceOpts = { romixIters = 1, pbBlocks = 1 } })
    local cbA, cbB = 0, 0
    local keyA, keyB
    assert(kdf:derive("first-password", function(k) cbA = cbA + 1; keyA = k end))
    -- Let part of A compute before replacing it.
    for _ = 1, 40 do
      local item = popOne()
      if item then item.fn() end
    end
    eq(cbA, 0)
    assert(kdf:derive("second-password", function(k) cbB = cbB + 1; keyB = k end))
    drain()
    eq(cbA, 0, "superseded derivation must never invoke callback")
    eq(keyA, nil)
    eq(cbB, 1, "new derivation invoked once")
    local expectedB = scryptLua.scryptSync("second-password", SMALL_PARAMS.salt, SMALL_PARAMS)
    eq(keyB, expectedB, "latest passphrase wins")
    eq(pending(), 0)
    eq(maxLiveFn(), 1, "never more than one live timer chain")
    kdf:teardown()
  end },

  { name = "cancel and teardown stop pending slices without callbacks", fn = function()
    local timers, pending, drain = makeQueue()
    local kdf = kdfMod.new({ native = nil, timers = timers, params = SMALL_PARAMS, sliceOpts = { romixIters = 1 } })
    local calls = 0
    kdf:derive("p1", function() calls = calls + 1 end)
    kdf:cancel()
    eq(pending(), 0, "cancel kills scheduled timer immediately")
    drain()
    eq(calls, 0)

    kdf:derive("p2", function() calls = calls + 1 end)
    kdf:teardown()
    eq(pending(), 0)
    drain()
    eq(calls, 0)
    local ok, err = kdf:derive("p3", function() calls = calls + 1 end)
    eq(ok, nil)
    eq(err, "closed")
    eq(calls, 0)
  end },

  { name = "CSPRNG never uses math.random and supports native, file source and missing source", fn = function(stub)
    local native = assert(native_loader.load({ baseDir = rootDir() .. "/build/native" }))
    local kNative = kdfMod.new({ native = native, timers = { set = function() return 1 end, kill = function() return true end } })
    local savedRandom = math.random
    local okRun, errRun = pcall(function()
      math.random = function() error("math.random is forbidden for nonces") end
      for _ = 1, 50 do
        local n = kNative:randomNonce12()
        assert(type(n) == "string" and #n == 12)
      end
      assert(kNative:hasCsprng() == true)
    end)
    math.random = savedRandom
    assert(okRun, errRun)
    kNative:teardown()

    -- Fallback B with injected deterministic file source returning exact 12 bytes.
    local srcPath = rootDir() .. "/build/kdf_test_urandom_source.bin"
    local known = string.char(9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 255, 128, 77, 66, 55, 44)
    local f = assert(io.open(srcPath, "wb"))
    f:write(known)
    f:close()
    local kFile = kdfMod.new({
      native = nil,
      urandomPath = srcPath,
      timers = { set = function() return 1 end, kill = function() return true end },
    })
    eq(kFile:randomBytes(12), known:sub(1, 12))
    eq(kFile:randomNonce12(), known:sub(1, 12))
    assert(kFile:hasCsprng() == true)
    os.remove(srcPath)
    kFile:teardown()

    -- Missing native and unavailable source => clean nil (caller refuses ash), no fallback to math.random.
    local kNone = kdfMod.new({
      native = nil,
      urandomPath = rootDir() .. "/no_such_dir_for_csprng_12345/urandom",
      timers = { set = function() return 1 end, kill = function() return true end },
    })
    eq(kNone:randomBytes(12), nil)
    eq(kNone:randomNonce12(), nil)
    eq(kNone:hasCsprng(), false)
    kNone:teardown()
    eq(stub.pendingTimerCount(), 0)
  end },

  { name = "source guard: kdf modules contain no math.random", fn = function()
    for _, rel in ipairs({ "src/arksylab/kdf.lua", "src/arksylab/scrypt_lua.lua" }) do
      local f = assert(io.open(rootDir() .. "/" .. rel, "rb"))
      local text = f:read("*a")
      f:close()
      assert(text:find("math.random", 1, true) == nil, "math.random found in " .. rel)
    end
  end },
}
