local storeMod = require("arksylab.store")
local keyringMod = require("arksylab.keyring")
local kdfMod = require("arksylab.kdf")
local native_loader = require("arksylab.native_loader")
local scryptLua = require("arksylab.scrypt_lua")

local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

local function rootDir()
  return rawget(_G, "ARKSYLAB_TEST_ROOT") or "."
end

local function makeDir(mod, path)
  local acc = ""
  for seg in path:gmatch("[^/]+") do
    if path:sub(1, 1) == "/" and acc == "" then acc = "/" end
    acc = acc .. seg
    mod.mkdir(acc)
    acc = acc .. "/"
  end
  return true
end

local function makeNative()
  return assert(native_loader.load({ baseDir = rootDir() .. "/build/native" }))
end

local function makeTimersStub(stub)
  return {
    set = function(sec, fn) return tempTimer(sec, fn) end,
    kill = function(id) return killTimer(id) end,
  }
end

local function spyNative(realMod)
  local calls = 0
  return {
    mod = {
      scrypt = function(...) calls = calls + 1; return realMod.scrypt(...) end,
      random_bytes = function(n) return realMod.random_bytes(n) end,
      atomic_write = function(p, c) return realMod.atomic_write(p, c) end,
      mkdir = function(p) return realMod.mkdir(p) end,
    },
    count = function() return calls end,
  }
end

return {
  { name = "file store works identically with native atomic_write and pure-Lua rename", fn = function(stub)
    local m = makeNative()
    local base = stub.state.home .. "/stores"
    makeDir(m, base)
    for idx, native in ipairs({ m, false }) do
      local dir = base .. "/mode_" .. idx
      assert(makeDir(m, dir) == true)
      local opts = { dir = dir, native = native or nil }
      local s1 = storeMod.forCharacter(opts, 101)
      assert(s1.path ~= nil and s1.path:find("arksylab_char_101", 1, true) ~= nil)
      assert(s1:set("passphrase", "pw_" .. idx) == true)
      assert(s1:set("width", 80) == true)
      local s2 = storeMod.forCharacter(opts, 101)
      eq(s2:get("passphrase"), "pw_" .. idx)
      eq(s2:get("width"), 80)
      assert(s2:remove("width") == true)
      local s3 = storeMod.forCharacter(opts, 101)
      eq(s3:get("width"), nil)
      eq(s3:get("passphrase"), "pw_" .. idx)
    end
  end },

  { name = "unknown character id uses RAM-only store without creating files", fn = function(stub)
    local m = makeNative()
    local dir = stub.state.home .. "/ram_test"
    assert(makeDir(m, dir) == true)
    local s = storeMod.forCharacter({ dir = dir, native = m }, nil)
    eq(s.path, nil)
    assert(s:set("passphrase", "ephemeral") == true)
    eq(s:get("passphrase"), "ephemeral")
    local fresh = storeMod.forCharacter({ dir = dir, native = m }, nil)
    eq(fresh:get("passphrase"), nil, "fresh RAM store is empty")
    eq(s:remove("passphrase"), true)
  end },

  { name = "store ignores malicious disk file content without executing it and recovers on write", fn = function(stub)
    local m = makeNative()
    local dir = stub.state.home .. "/hostile_store"
    assert(makeDir(m, dir) == true)
    local s = storeMod.forCharacter({ dir = dir, native = m }, 777)
    local marker = rootDir() .. "/build/arksylab_store_inject_marker.tmp"
    os.remove(marker)
    local wf = assert(io.open(s.path, "wb"))
    wf:write('return { ["passphrase"] = io.open("' .. marker .. '", "w"):write("x") }')
    wf:close()
    eq(s:get("passphrase"), nil, "malicious chunk rejected by safedata")
    eq(io.open(marker, "rb"), nil, "payload side effect not executed")
    assert(s:set("passphrase", "clean-pass") == true)
    local s2 = storeMod.forCharacter({ dir = dir, native = m }, 777)
    eq(s2:get("passphrase"), "clean-pass")
  end },

  { name = "keyring saves key next to passphrase and reloads with ZERO scrypt calls", fn = function(stub)
    local realNative = makeNative()
    local spy = spyNative(realNative)
    local dir = stub.state.home .. "/ring_cache"
    assert(makeDir(spy.mod, dir))
    local store = storeMod.forCharacter({ dir = dir, native = spy.mod }, 4242)

    local kdf1 = kdfMod.new({ native = spy.mod })
    local ring1 = keyringMod.new({ store = store, kdf = kdf1 })
    local done1 = false
    ring1:setPassphrase("vector-passphrase", function(ok) done1 = ok end)
    eq(done1, true)
    eq(spy.count(), 1, "first password set derives exactly once")
    local k1 = ring1:getKey()
    assert(type(k1) == "string" and #k1 == 32)

    -- Verify raw file physically holds both passphrase and binary key together.
    local rf = assert(io.open(store.path, "rb"))
    local rawText = rf:read("*a")
    rf:close()
    assert(rawText:find("vector-passphrase", 1, true) ~= nil, "passphrase in file")
    assert(rawText:find(k1, 1, true) ~= nil, "binary derived key present in same file")

    ring1:close()
    eq(ring1:getKey(), nil, "RAM key cleared on close")

    local store2 = storeMod.forCharacter({ dir = dir, native = spy.mod }, 4242)
    local kdf2 = kdfMod.new({ native = spy.mod })
    local ring2 = keyringMod.new({ store = store2, kdf = kdf2 })
    local loadOk, loadReason
    local ret = ring2:load(function(ok, why) loadOk = ok; loadReason = why end)
    eq(ret, true, "load reports immediate cached hit")
    eq(loadOk, true)
    eq(loadReason, "cached")
    eq(ring2:getKey(), k1)
    eq(spy.count(), 1, "RELOGIN CACHE HIT: zero additional scrypt calls")
    ring2:close()
  end },

  { name = "keyring invalidates stale kdfTag and short key then re-caches with one derive", fn = function(stub)
    local realNative = makeNative()
    local spy = spyNative(realNative)
    local dir = stub.state.home .. "/ring_stale"
    assert(makeDir(spy.mod, dir))

    local store = storeMod.forCharacter({ dir = dir, native = spy.mod }, 5151)
    local ring = keyringMod.new({ store = store, kdf = kdfMod.new({ native = spy.mod }) })
    ring:setPassphrase("my passphrase")
    eq(spy.count(), 1)
    local goodKey = ring:getKey()
    ring:close()

    -- Corrupt saved key length.
    store:set("derivedKey", "short")
    local storeB = storeMod.forCharacter({ dir = dir, native = spy.mod }, 5151)
    local ringB = keyringMod.new({ store = storeB, kdf = kdfMod.new({ native = spy.mod }) })
    eq(ringB:load(), false, "load starts async/async-pending recompute when key invalid")
    assert(spy.count() >= 1)
    ringB:close()

    -- Corrupt kdfTag with new ring, native derives synchronously so reload check exact.
    local storeC = storeMod.forCharacter({ dir = dir, native = spy.mod }, 5151)
    storeC:set("kdfTag", "stale-tag")
    local before = spy.count()
    local ringC = keyringMod.new({ store = storeC, kdf = kdfMod.new({ native = spy.mod }) })
    local okFlag
    eq(ringC:load(function(ok) okFlag = ok end), false, "load with stale tag reports not-immediate")
    eq(okFlag, true)
    eq(spy.count(), before + 1, "stale kdfTag triggers exactly one re-derivation")
    eq(ringC:getKey(), goodKey)
    ringC:close()

    -- Next reload after fresh tag written must hit cache with 0 derives again.
    local storeD = storeMod.forCharacter({ dir = dir, native = spy.mod }, 5151)
    local beforeD = spy.count()
    local ringD = keyringMod.new({ store = storeD, kdf = kdfMod.new({ native = spy.mod }) })
    eq(ringD:load(), true)
    eq(spy.count(), beforeD, "tag rewritten so subsequent load cached")
    ringD:close()
  end },

  { name = "keyring getKey never derives and clear wipes passphrase and key", fn = function(stub)
    local m = makeNative()
    local spy = spyNative(m)
    local dir = stub.state.home .. "/ring_clear"
    assert(makeDir(spy.mod, dir))
    local store = storeMod.forCharacter({ dir = dir, native = spy.mod }, 6161)
    local ring = keyringMod.new({ store = store, kdf = kdfMod.new({ native = spy.mod }) })
    eq(ring:getKey(), nil)
    eq(spy.count(), 0, "getKey does not compute")
    ring:setPassphrase("temp pass")
    eq(spy.count(), 1)
    ring:clear()
    eq(ring:getKey(), nil)
    eq(ring:hasPassphrase(), false)
    eq(store:get("passphrase"), nil)
    eq(store:get("derivedKey"), nil)
    eq(store:get("kdfTag"), nil)
    eq(io.open(store.path, "rb"), nil, "empty store file removed from disk")
    eq(spy.count(), 1)
    ring:close()
  end },

  { name = "per-character stores isolate passphrases and keys between characters", fn = function(stub)
    local m = makeNative()
    local dir = stub.state.home .. "/ring_iso"
    assert(makeDir(m, dir))
    local sA = storeMod.forCharacter({ dir = dir, native = m }, 1001)
    local sB = storeMod.forCharacter({ dir = dir, native = m }, 2002)
    local rA = keyringMod.new({ store = sA, kdf = kdfMod.new({ native = m }) })
    local rB = keyringMod.new({ store = sB, kdf = kdfMod.new({ native = m }) })
    rA:setPassphrase("pass A")
    rB:setPassphrase("pass B")
    assert(rA:getKey() ~= rB:getKey())
    local keyA, keyB = rA:getKey(), rB:getKey()
    rA:close()
    rB:close()

    local rA2 = keyringMod.new({ store = storeMod.forCharacter({ dir = dir, native = m }, 1001), kdf = kdfMod.new({ native = m }) })
    local rB2 = keyringMod.new({ store = storeMod.forCharacter({ dir = dir, native = m }, 2002), kdf = kdfMod.new({ native = m }) })
    rA2:load()
    rB2:load()
    eq(rA2:getPassphrase(), "pass A")
    eq(rB2:getPassphrase(), "pass B")
    eq(rA2:getKey(), keyA, "reloaded char A key matches original A")
    eq(rB2:getKey(), keyB, "reloaded char B key matches original B")
    assert(rA2:getKey() ~= rB2:getKey())
    rA2:close()
    rB2:close()
  end },

  { name = "keyring with fallback B ignores superseded derivation and writes only latest key", fn = function(stub)
    local m = makeNative()
    local dir = stub.state.home .. "/ring_race_b"
    assert(makeDir(m, dir))
    local timers
    -- Use custom cancellable queue for real cancel semantics.
    local byId, nextId, pendingList = {}, 0, {}
    timers = {
      set = function(_, fn) nextId = nextId + 1; byId[nextId] = fn; return nextId end,
      kill = function(id) byId[id] = nil return true end,
    }
    local function drainAll()
      while true do
        local id, fn = next(byId)
        if not id then break end
        byId[id] = nil
        fn()
      end
    end
    local smallParams = { salt = "b-salt", N = 64, r = 2, p = 1, dkLen = 32 }
    local tagB = "test-small-kdf-tag"
    local store = storeMod.forCharacter({ dir = dir, native = m }, 7001)
    local kdfB = kdfMod.new({ native = nil, timers = timers, params = smallParams, sliceOpts = { romixIters = 2, pbBlocks = 2 } })
    local ring = keyringMod.new({ store = store, kdf = kdfB, kdfTag = tagB })
    local finished = 0
    ring:setPassphrase("old pass A", function() finished = finished + 1 end)
    for _ = 1, 10 do
      local id, fn = next(byId)
      if id then byId[id] = nil; fn() end
    end
    ring:setPassphrase("new pass B", function() finished = finished + 1 end)
    drainAll()
    eq(finished, 1, "only latest setPassphrase finished")
    local expected = scryptLua.scryptSync("new pass B", smallParams.salt, smallParams)
    eq(ring:getKey(), expected, "RAM key matches latest passphrase")
    ring:close()

    local spyB = spyNative(m)
    local freshRing = keyringMod.new({
      store = storeMod.forCharacter({ dir = dir, native = m }, 7001),
      kdf = kdfMod.new({ native = spyB.mod, timers = timers, params = smallParams }),
      kdfTag = tagB,
    })
    eq(freshRing:load(), true, "persisted key loads from cache across sessions")
    eq(spyB.count(), 0, "reload of fallback-derived key runs zero native scrypt")
    eq(freshRing:getKey(), expected, "persisted fallback key matches expected")
    freshRing:close()
    ring:close()
  end },
}
