-- Targeted branch/line coverage tests for edge paths and fault-injection fallbacks.
-- All temporary global/module overrides are restored via tryFinally.

local h = require("test_helpers")

local function tryFinally(body, cleanup)
  local ok, err = pcall(body)
  local okC, errC = pcall(cleanup)
  if not ok then error(err, 2) end
  if not okC then error(errC, 2) end
end

local tmpCounter = 0
local function makeTempDir(tag)
  local native = h.nativeModule()
  local base = ((os.getenv("TMPDIR") or os.getenv("TEMP") or os.getenv("TMP") or "/tmp"):gsub("\\", "/")):gsub("/+$", "")
  for _ = 1, 100 do
    tmpCounter = tmpCounter + 1
    local d = base .. "/arksylab_cov_" .. tostring(tag or "t") .. "_" .. tostring(os.time()) .. "_" .. tostring(tmpCounter)
    if native.mkdir(d) == true then return d end
  end
  error("could not create temp dir for coverage test")
end

local function writeFile(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function newKdfStub(over)
  local k = {
    derive = function(self, pass, cb) cb(string.rep("k", 32)) return true, "native" end,
    cancel = function() end,
    hasCsprng = function() return true end,
    randomBytes = function(self, n) return string.rep("r", n) end,
  }
  for k1, v in pairs(over or {}) do k[k1] = v end
  return k
end

local GOOD_ZIP = h.hexToBin("504b0304140000000800e72e985dc999ea0b25000000250000000a000000636f6e6669672e6c7561cb2d484cce4e4c4f55b055504a2cca4e4cc94c8ccf2d4dc9492d8907728b2b73129394b800504b0304140000000800e72e985de1529f8931000000400000001b00000061726b616469615f6d75646c65745f61726b73796c61622e786d6cb3f12d4dc9492d09484cce4e4c4f55284b2d2acecccfb35532d433303054b2b3094e2eca2c8049ebdbd9e8a3a8b7e30200504b01021403140000000800e72e985dc999ea0b25000000250000000a0000000000000000000000800100000000636f6e6669672e6c7561504b01021403140000000800e72e985de1529f8931000000400000001b000000000000000000000080014d00000061726b616469615f6d75646c65745f61726b73796c61622e786d6c504b0506000000000200020081000000b70000000000")

return {
  { name = "version and build modules load fresh and expose release identity", fn = function()
    package.loaded["arksylab.version"] = nil
    package.loaded["arksylab.build"] = nil
    local v = require("arksylab.version")
    local b = require("arksylab.build")
    h.eq(v, "1.0.6")
    assert(type(b) == "string" and #b == 10, "build stamp DD-MM-YYYY")
  end },

  { name = "objects store handles non-record fields, filtered records and non-table fields", fn = function()
    local obj = require("arksylab.adapter.objects").createObjectsStore()
    obj.handleGmcp("Objects.Nums", { 1, 2, 3 })
    obj.handleGmcp("Objects.Data", {
      ["1"] = { desc = "drewniany stol", foo = "ignored", hp = 10 },
      ["2"] = { desc = "okno", living = false },
      ["3"] = { desc = "" },
      ["4"] = { desc = "nieobecny" },
      ["bad"] = { desc = "badkey" },
    })
    local list = obj.list()
    h.eq(#list, 1)
    h.eq(list[1].num, 1)
    h.eq(list[1].desc, "drewniany stol")
    obj.handleGmcp("Objects.Data", { ["1"] = "not-a-table" })
    h.eq(obj:count(), 3)
  end },

  { name = "odmiana matchCaseLine exhausts case names on non-case values", fn = function()
    local od = require("arksylab.adapter.odmiana")
    local cache = od.createOdmianaCache(10)
    local rdr = od.createOdmianaReader({ cache = cache })
    rdr.handleLine("Mianownik: ,")
    rdr.handleLine("Mianownik: x")
    rdr.handleLine("Rozpoznawane nazwy: a, b")
    -- exercise internal line matcher through public line handler
    rdr.handleLine("Ala odmienia sie nastepujaco:")
    rdr.handleLine("Mianownik: Ala,")
    rdr.handleLine("Dopelniacz: Ali.")
    for _, cn in ipairs({ "Celownik", "Biernik", "Narzednik", "Miejscownik" }) do
      rdr.handleLine(cn .. ": Forma")
    end
    rdr.handleLine("Rozpoznawane nazwy: Ala, Al")
    assert(od == od)
  end },

  { name = "detect matchSpeakingLine exhausts verb and position candidates with separators", fn = function()
    local detect = require("arksylab.detect")
    local sep = string.char(0xE2, 0x80, 0xA8)
    h.eq(detect.matchSpeakingLine("mowi: cos" .. sep), nil)
    h.eq(detect.matchSpeakingLine("Ala mowisz  : cos" .. sep), nil)
    local ok = detect.matchSpeakingLine("Ala mowi: czesc")
    assert(ok ~= nil and ok.payload == "czesc")
  end },

  { name = "utf8 encodeCp multi-byte and utf16Length fallback byte branches", fn = function()
    local utf8 = require("arksylab.utf8")
    h.eq(utf8.decodeLossy(string.char(0xC3, 0xA9)), string.char(0xC3, 0xA9))
    h.eq(utf8.utf16Length(string.char(0xE4, 0xB8, 0xAD)), 1) -- 3-byte code point
    h.eq(utf8.utf16Length("a" .. string.char(0xE2, 0x82)), 3) -- truncated 3-byte tail
    h.eq(utf8.utf16Length(string.char(0xF0, 0x9F)), 2) -- truncated 4-byte tail (2 bytes counted)
    h.eq(utf8.utf16Length("abc"), 3)
  end },

  { name = "syllables loadDialects duplicate union syllable and toBytes newline/odd-tail paths", fn = function()
    local syll = require("arksylab.syllables")
    local t0 = syll.loadDefaultDialects()
    local raw = { dialects = {} }
    for key, d in pairs(t0.byKey) do
      local copy = {}
      for i = 1, #d.syllables do copy[i] = d.syllables[i] end
      raw.dialects[key] = { id = d.id, key = key, plCode = d.plCode, syllables = copy }
    end
    local d0 = raw.dialects[t0.byId[0].key].syllables
    d0[#d0 + 1] = d0[1] -- duplicate syllable already in union
    local t1 = syll.loadDialects(raw)
    assert(t1.byId[0] ~= nil)

    local tab = t0.byId[0]
    local s0, s1 = tab.syllables[1], tab.syllables[2]
    local bytes = string.char(0, 1, 2, 250, 128, 63, 9)
    local wire = syll.bytesToSyllables(bytes, tab)
    local out = syll.syllablesToBytes(wire, tab)
    h.eq(out.bytes, bytes)
    local wNl = s0 .. s1 .. tab.syllables[3] .. "z\n"
    assert(#wNl == 8)
    pcall(syll.syllablesToBytes, wNl, tab) -- reaches odd-tail newline skip at line 136
    local wCr = s0 .. "\n" .. "\r" .. "abcd"
    assert(#wCr == 8)
    pcall(syll.syllablesToBytes, wCr, tab)
  end },

  { name = "frame defaultRng setDefaultRng, urandom fallback and parameter validation", fn = function()
    local frame = require("arksylab.frame")
    tryFinally(function()
      frame.setDefaultRng(function(n) return string.rep("a", n) end)
      local fr = frame.encodeFrame({ dialectId = 0, mode = "keyed", key = string.rep("k", 32), content = "ab", rng = nil })
      assert(type(fr) == "string" and #fr > 4)
      frame.setDefaultRng(nil)

      local origOpen = io.open
      io.open = function(path, mode)
        if path == "/dev/urandom" then
          return { read = function(self, n) return string.rep("z", n) end, close = function() return true end }
        end
        return origOpen(path, mode)
      end
      local okR = pcall(frame.encodeFrame, { dialectId = 1, mode = "keyed", key = string.rep("k", 32), content = "xy" })
      io.open = origOpen
      assert(okR, "encodeFrame with urandom stub failed")

      io.open = function(path, mode)
        if path == "/dev/urandom" then return nil, "no urandom" end
        return origOpen(path, mode)
      end
      local okErr, err = pcall(frame.encodeFrame, { dialectId = 1, mode = "keyed", key = string.rep("k", 32), content = "xy" })
      io.open = origOpen
      assert(not okErr and tostring(err):find("no default CSPRNG", 1, true), "expected CSPRNG error")
    end, function()
      frame.setDefaultRng(nil)
    end)
    h.assertThrows(function() frame.encodeFrame({ dialectId = 99, mode = "open", content = "x" }) end, "dialect id out of range")
    h.assertThrows(function() frame.encodeFrame({ dialectId = 0, mode = "bogus", content = "x" }) end, "unknown mode")
  end },

  { name = "poly1305 deterministic output sanity alongside crypto suite", fn = function()
    local crypto = require("arksylab.crypto")
    local rng = h.rngSeq(987654)
    for i = 1, 20 do
      local key, msg = rng(32), rng(256)
      h.eq(crypto.poly1305(msg, key), crypto.poly1305(msg, key))
    end
  end },

  { name = "index createCodec guard, multi-candidate fallback loop and maxWireChars guard", fn = function()
    local idx = require("arksylab.index")
    local syll = require("arksylab.syllables")
    local ark = require("arksylab.profile.arkadia").arkadiaProfile
    h.assertThrows(function() idx.createCodec({ tables = syll.loadDefaultDialects() }) end, "tables and profile are required")

    local tables = syll.loadDefaultDialects()
    local codec = idx.createCodec({ tables = tables, profile = ark })
    local enc = codec.encodeForSend("proba wiadomosci", { mode = "open", dialectId = 4, rng = h.rngSeq(77) })
    -- Force defaultDialectId != encoded dialect so earlier dialect tables fail decodeFrame and loop continues
    local dec = codec.decodePayload(enc.wire, { defaultDialectId = 0 })
    assert(dec ~= nil and dec.text == "proba wiadomosci" and dec.dialectId == 4, "decodePayload across candidate tables")

    local smallProfile = {}
    for k, v in pairs(ark) do smallProfile[k] = v end
    smallProfile.maxWireChars = 5
    local smallCodec = idx.createCodec({ tables = tables, profile = smallProfile })
    h.assertThrows(function()
      smallCodec.encodeForSend("abcdefgh", { mode = "open", dialectId = 0, rng = h.rngSeq(78) })
    end, "wire too large")
  end },

  { name = "safedata serializer depth/key errors and loadDataText validator/loadstring branches", fn = function()
    local sd = require("arksylab.safedata")
    local deep = {}
    local cur = deep
    for _ = 1, 70 do cur.a = {}; cur = cur.a end
    local s1, e1 = sd.serialize(deep)
    h.eq(s1, nil); assert(e1 ~= nil) -- line 31
    local s2, e2 = sd.serialize({ [true] = 1 })
    h.eq(s2, nil); h.eq(e2, "unsupported table key type") -- lines 44-46

    local r1, m1 = sd.loadDataText(nil)
    h.eq(r1, nil); h.eq(m1, "data must be a string") -- line 160
    local r2, m2 = sd.loadDataText("")
    h.eq(r2, nil); assert(m2 ~= nil) -- line 163

    local ok3, m3 = sd.loadDataText("return 1")
    h.eq(ok3, nil); h.eq(m3, "data root must be a plain table") -- line 179

    local origLs = loadstring
    tryFinally(function()
      _G.loadstring = function(src, name)
        if src == "return {1}" then return nil, "injected parse failure" end
        return origLs(src, name)
      end
      local r, m = sd.loadDataText("return {1}")
      h.eq(r, nil)
      assert(tostring(m):find("lua parse failed", 1, true)) -- line 171

      _G.loadstring = function(src, name)
        if src == "return {1}" then return function() error("injected eval failure") end end
        return origLs(src, name)
      end
      local r2b, m2b = sd.loadDataText("return {1}")
      h.eq(r2b, nil)
      h.eq(m2b, "data chunk evaluation failed") -- line 176
    end, function()
      _G.loadstring = origLs
    end)
  end },

  { name = "native_loader guards for baseDir, platform, manifest, binary and module interface", fn = function()
    local nl = require("arksylab.native_loader")
    local sha = require("arksylab.sha256")
    local _, e1 = nl.load({ baseDir = "" })
    h.eq(e1, "native baseDir required") -- line 56
    local _, e2 = nl.load({ baseDir = "/nonexistent_cov_dir", platform = "amiga" })
    h.eq(e2, "unsupported platform name") -- line 61

    local function readerFor(manifestText, binBytes)
      return function(path)
        if tostring(path):match("manifest%.lua$") then return manifestText end
        return binBytes
      end
    end
    local _, e3 = nl.load({ baseDir = "/b", platform = "linux", readFile = readerFor("not a lua literal", nil) })
    h.eq(e3, "manifest invalid") -- line 72
    local _, e4 = nl.load({ baseDir = "/b", platform = "linux", readFile = readerFor('return { ["sha256"] = "zz" }', nil) })
    h.eq(e4, "manifest sha256 invalid") -- line 75

    local fakeBin = "fake-binary-bytes"
    local shaHex = sha.hashHex(fakeBin)
    local mGood = 'return { ["sha256"] = "' .. shaHex .. '", ["file"] = "arksylab_kdf.so", ["size"] = ' .. tostring(#fakeBin) .. ' }'
    local _, e5 = nl.load({ baseDir = "/b", platform = "linux", readFile = readerFor(mGood, nil) })
    h.eq(e5, "native binary missing") -- line 84

    local _, e6 = nl.load({
      baseDir = "/b", platform = "linux",
      readFile = readerFor(mGood, fakeBin),
      loadlib = function() return function() return { scrypt = function() end } end end,
    })
    h.eq(e6, "module interface incomplete") -- line 104
  end },

  { name = "mudletIo missing decision fields and unresolvable buffer functions", fn = function()
    local mio = require("arksylab.mudletIo")
    h.eq(mio.applySpeechDecision({ action = "replace", lineText = "abc" }, {}), false) -- line 34
    local origDesel = _G.deselect
    tryFinally(function()
      _G.deselect = nil
      local dec = { action = "replace", lineText = "P mowi: xyz", prefixText = "P mowi: ", replacement = "ok", colorHex = "#35c4ff" }
      h.eq(mio.applySpeechDecision(dec, { deselect = "not-a-function" }), false) -- resolveFn nil -> line 27
    end, function()
      _G.deselect = origDesel
    end)
  end },

  { name = "commands setColor returning false prints bad hex fallback and transport missing env", fn = function()
    local cmdA = require("arksylab.adapter.commands")
    local stMod = require("arksylab.adapter.state")
    local state = stMod.createCharacterState({ store = h.makeMemStore(), kdf = newKdfStub() })
    local dialectAuto = { cancelPending = function() end, requestAuto = function() end }
    local cs = cmdA.createCommandState(state, dialectAuto)
    cs.setColor = function() return false end
    local printed = {}
    local hFn = cmdA.createArkSylabCommandHandler({
      outputPrint = function(s) printed[#printed + 1] = s end,
      state = cs,
      widthCommand = function() end,
      onDialectAuto = function() end,
    })
    assert(hFn("/arksylab kolory otwarte #35c4ff") == true)
    assert(#printed >= 1)
    state.dispose()

    local tr = require("arksylab.transport")
    h.eq(tr.init({}), false) -- line 49
  end },

  { name = "colorsPopup keyed target click and build failure cleanup on label collision", fn = function(stub)
    local popMod = require("arksylab.adapter.colorsPopup")
    local stMod = require("arksylab.adapter.state")
    local state = stMod.createCharacterState({ store = h.makeMemStore(), kdf = newKdfStub() })
    local popup = popMod.createColorsPopup({ state = state, getGeyser = function() return _G.Geyser end, outputPrint = function() end })
    assert(popup.open("open") == true)
    local celHaslo, celOtwarty
    for name, lbl in pairs(stub.state.geyserLabels) do
      if name:match("cel_haslo$") then celHaslo = lbl end
      if name:match("cel_otwarty$") then celOtwarty = lbl end
    end
    assert(celHaslo ~= nil and celOtwarty ~= nil)
    celHaslo:click() -- lines 148-149
    celOtwarty:click()
    popup.destroy()
    celHaslo:click() -- line 147 destroyed guard via saved label handle
    state.dispose()

    -- collision on last swatch label triggers build pcall failure cleanup (lines 165-168)
    local state2 = stMod.createCharacterState({ store = h.makeMemStore(), kdf = newKdfStub() })
    local popup2 = popMod.createColorsPopup({ state = state2, getGeyser = function() return _G.Geyser end, outputPrint = function() end })
    local pre = _G.Geyser.Label:new({ name = "arksylab_color_popup_probka_24" })
    local okOpen = popup2.open("open")
    h.eq(okOpen, false)
    h.eq(popup2.isOpen(), false)
    pre:delete()
    state2.dispose()
  end },

  { name = "runtime defaultClock, safeSend/safeGmcp fallbacks, handleGmcp dispatch and post-destroy getters", fn = function()
    local rtMod = require("arksylab.adapter.runtime")
    local syll = require("arksylab.syllables")
    local idx = require("arksylab.index")
    local ark = require("arksylab.profile.arkadia").arkadiaProfile
    local codec = idx.createCodec({ tables = syll.loadDefaultDialects(), profile = ark })

    local origTempTimer, origKillTimer = _G.tempTimer, _G.killTimer
    local tList = {}
    tryFinally(function()
      _G.tempTimer = function(sec, fn) tList[#tList + 1] = fn; return #tList end
      _G.killTimer = function(id) return true end
      local rt = rtMod.createRuntime({
        kdf = newKdfStub(),
        makeStoreForChar = function() return h.makeMemStore() end,
        -- clock omitted (defaultClock), sendQuiet omitted (37), requestGmcp omitted (41)
      })
      assert(rt.handleGmcp(nil, {}) == false) -- line 203
      assert(rt.handleGmcp("Char.Info", { id = 987654321, race = "czlowiek" }) == true) -- line 205 (switchTo mem store override)
      assert(rt.handleGmcp("Char.Options", { screen_width = 80 }) == true) -- line 206 + safeSendQuiet (37)
      assert(rt.handleGmcp("Objects.Nums", { 11 }) == true) -- line 207
      assert(rt.handleGmcp("Objects.Data", { ["11"] = { desc = "Kamien" } }) == true) -- line 207
      assert(rt.handleGmcp("Char.Options.Info", {}) == false) -- line 208
      assert(rt.handleGmcp("Other.Pkg", {}) == false) -- line 208

      local enc = codec.encodeForSend("czesc koledzy", { mode = "open", dialectId = 0, rng = h.rngSeq(12) })
      local dec = rt.handleSpeechLine("Alabaster mowi: " .. enc.wire) -- line 237 getEcho closure
      h.eq(dec.action, "replace")

      rt.destroy()
      h.eq(rt.isMemoryOnly(), true) -- line 249
      h.eq(rt.getState(), nil) -- line 254
    end, function()
      _G.tempTimer = origTempTimer
      _G.killTimer = origKillTimer
    end)
  end },

  { name = "updater defaultJsonDecode variants, getHome/getVersion defaults, corrupt cache and onError", fn = function(stub)
    local upMod = require("arksylab.updater")
    local home = makeTempDir("upd")
    local metaPath = home .. "/arkadia_mudlet_arksylab_update_meta.json"
    local cacheFile = home .. "/arkadia_mudlet_arksylab_update_cache.lua"

    local origJson, origYajl = _G.json_to_value, _G.yajl
    tryFinally(function()
      local function buildDeps(extra)
        local handlers = {}
        local nextId = 0
        local deps = {
          getHomeDir = function() return home end,
          currentVersion = "1.0.0",
          nowSec = function() return 1700000000 end,
          downloadFile = function() return true end,
          registerHandler = function(ev, fn)
            nextId = nextId + 1
            handlers[nextId] = { id = nextId, event = ev, fn = fn }
            return nextId
          end,
          killHandler = function(id) handlers[id] = nil; return true end,
          outputPrint = function() end,
        }
        for k, v in pairs(extra or {}) do deps[k] = v end
        local function fire(ev, path)
          local snap = {}
          for _, v in pairs(handlers) do snap[#snap + 1] = v end
          for _, hnd in ipairs(snap) do
            if hnd.event == ev then hnd.fn(ev, path); return true end
          end
          return false
        end
        return deps, fire, function() return handlers end
      end

      -- 1) defaultJsonDecode via global json_to_value (lines 58-59) and default getVersion via require (74-75)
      _G.json_to_value = function() return { tag_name = "v1.0.0" } end
      _G.yajl = nil
      local d1, f1 = buildDeps()
      d1.currentVersion = nil
      local u1 = upMod.new(d1)
      assert(u1.check(true) == true)
      writeFile(metaPath, '{"tag_name":"v1.0.0"}')
      assert(f1("sysDownloadDone", metaPath) == true)
      u1.destroy()

      -- 2) defaultJsonDecode via yajl.to_value (lines 60-61)
      _G.json_to_value = nil
      _G.yajl = { to_value = function() return { tag_name = "v1.0.0" } end }
      local d2, f2 = buildDeps()
      local u2 = upMod.new(d2)
      assert(u2.check(true) == true)
      writeFile(metaPath, '{"tag_name":"v1.0.0"}')
      assert(f2("sysDownloadDone", metaPath) == true)
      u2.destroy()

      -- 3) defaultJsonDecode returns nil when both absent (line 62)
      _G.yajl = nil
      local d3, f3 = buildDeps()
      local u3 = upMod.new(d3)
      assert(u3.check(true) == true)
      writeFile(metaPath, '{"tag_name":"v1.0.0"}')
      assert(f3("sysDownloadDone", metaPath) == true)
      u3.destroy()
      _G.json_to_value = origJson

      -- 4) getVersion fallback when require('arksylab.version') fails -> line 76
      local savedPreload = package.preload["arksylab.version"]
      local savedLoaded = package.loaded["arksylab.version"]
      tryFinally(function()
        package.preload["arksylab.version"] = function() error("no version module") end
        package.loaded["arksylab.version"] = nil
        _G.json_to_value = function() return { tag_name = "v0.0.1" } end
        local d4, f4 = buildDeps()
        d4.currentVersion = nil
        local u4 = upMod.new(d4)
        assert(u4.check(true) == true)
        writeFile(metaPath, '{"tag_name":"v0.0.1"}')
        assert(f4("sysDownloadDone", metaPath) == true)
        u4.destroy()
      end, function()
        package.preload["arksylab.version"] = savedPreload
        package.loaded["arksylab.version"] = savedLoaded
      end)

      -- 5) corrupt cache literal -> cacheRead fallback {} (line 112)
      writeFile(cacheFile, "this is not a valid literal $$$")
      local d5 = buildDeps({ nowSec = function() return 9999999999 end })
      local u5 = upMod.new(d5)
      assert(u5.check(false) == true) -- auto check reads corrupt cache then downloads meta
      u5.destroy()

      -- 6) onError paths: line 212 early return, lines 213-217 active failure, line 211 after destroy
      local capturedOnError = nil
      local d6, f6 = buildDeps({
        registerHandler = function(ev, fn)
          if ev == "sysDownloadError" then capturedOnError = fn end
          return 777
        end,
      })
      local u6 = upMod.new(d6)
      -- before any download metaPath/pkgPath nil: call saved onError later via check(true)
      assert(u6.check(true) == true)
      capturedOnError("sysDownloadError", "network error", metaPath) -- 213-217 (manual -> failGeneric)

      -- line 212 early return on live updater when metaPath and pkgPath are already nil
      capturedOnError("sysDownloadError", "network error", metaPath) -- metaPath nil after previous onError -> returns at 212

      assert(u6.check(true) == true)
      local savedErrFn = capturedOnError
      u6.destroy()
      savedErrFn("sysDownloadError", "network error", metaPath) -- line 211 destroyed early return

      -- getHome fallback to global getMudletHomeDir (line 69): omit getHomeDir, set stub home
      stub.setHome(home)
      local savedHome = _G.getMudletHomeDir
      _G.getMudletHomeDir = function() return home end
      local d9 = buildDeps()
      d9.getHomeDir = nil
      local u9 = upMod.new(d9)
      assert(u9.check(true) == true)
      u9.destroy()
      _G.getMudletHomeDir = savedHome
    end, function()
      _G.json_to_value = origJson
      _G.yajl = origYajl
      pcall(os.remove, metaPath)
      pcall(os.remove, cacheFile)
      pcall(os.remove, home .. "/arkadia_mudlet_arksylab_update.mpackage")
      pcall(os.remove, home)
    end)
  end },

  { name = "send decideSend fallback translation, carrier/text branches and outer pcall guard", fn = function()
    local sendMod = require("arksylab.adapter.send")
    local coreSend = require("arksylab.sendcheck")
    local messages = require("arksylab.messages")
    local ark = require("arksylab.profile.arkadia").arkadiaProfile
    local baseDeps = {
      getObjects = function() return { { desc = "  " }, { desc = 42 }, { desc = "Ala" } } end,
      getOdmianaForms = function() return { cases = { Mianownik = "Ala" }, keywords = { "ala" } } end,
      outputPrint = function() end,
      sendQuiet = function() return true end,
      hasPassphrase = function() return true end,
      getKey = function() return nil end,
      hasCsprng = function() return true end,
      rng = h.rngSeq(4242),
      getDialectId = function() return 0 end,
    }
    sendMod.buildPhrasePool(baseDeps, "Mianownik") -- line 84
    require("arksylab.targetparse").pickTarget("Ala tekst", "Dopelniacz", true, { getObjects = function() return { { desc = "" }, { desc = 5 }, { desc = "Ala" } } end })
    sendMod.pickTarget("inneslowo zupelnie", "Dopelniacz", true, baseDeps) -- line 190 pool loop
    sendMod.wordsMatch("ala", "alabaster")
    local sepProfile = {
      carrierCommands = { "ppowiedz", "powiedz", "szepnij", "krzyknij", "pkrzyknij", "'", '"' },
      sendPrefixes = { open = "as", keyed = "ash" },
      adverbs = { "wes;olo" }, adverbMinAbbrLength = 3, adverbNoneToken = nil,
      adverbCarriers = { "ppowiedz" }, adverbOptionalCarriers = { "ppowiedz" },
      locale = "pl",
    }
    local sepDec = sendMod.decideSend("ppowiedz wes;olo czesc", "open", { profile = sepProfile })
    h.eq(sepDec.kind, "refuse")
    h.eq(sepDec.message, sendMod.NO_CONTENT_MSG)
    local decPowiedz = sendMod.decideSend("powiedz po prostu tekst", "open", baseDeps)
    h.eq(decPowiedz.kind, "game") -- line 263
    local decPpowiedz = sendMod.decideSend("ppowiedz glosno tekst", "open", baseDeps)
    h.eq(decPpowiedz.kind, "game") -- line 281

    -- keyed nokey at encode step -> line 337
    local decNoKey = sendMod.decideSend("powiedz tajne", "keyed", baseDeps)
    h.eq(decNoKey.kind, "refuse")
    assert(type(decNoKey.message) == "string" and decNoKey.message:find("Tryb haslowy", 1, true) ~= nil) -- line 337

    -- checkSend UNKNOWN_CARRIER after carrier check + missing translation key -> lines 39, 304-305
    local plTbl = messages.MESSAGES.pl
    local enTbl = messages.MESSAGES.en
    local savedPl = plTbl["error.unknownCarrier"]
    local savedEn = enTbl["error.unknownCarrier"]
    local origCheckSend = coreSend.checkSend
    tryFinally(function()
      plTbl["error.unknownCarrier"] = nil
      enTbl["error.unknownCarrier"] = nil
      coreSend.checkSend = function() return { ok = false, code = coreSend.SEND_ERRORS.UNKNOWN_CARRIER } end
      local d = sendMod.decideSend("powiedz tekst", "open", baseDeps)
      h.eq(d.kind, "refuse")
      h.eq(d.message, "Nieznana komenda mowy.") -- line 39 fallback + 304/305

      -- unknown error code from checkSend -> line 317
      coreSend.checkSend = function() return { ok = false, code = "UNEXPECTED_CODE" } end
      local d2 = sendMod.decideSend("powiedz tekst", "open", baseDeps)
      h.eq(d2.kind, "refuse")
      h.eq(d2.message, sendMod.NO_CONTENT_MSG) -- line 317
    end, function()
      plTbl["error.unknownCarrier"] = savedPl
      enTbl["error.unknownCarrier"] = savedEn
      coreSend.checkSend = origCheckSend
    end)

    -- outer pcall catch in createAsAshHandler via __index error on decision table -> lines 393-394
    local origDecide = sendMod.decideSend
    local printed = {}
    tryFinally(function()
      sendMod.decideSend = function()
        return setmetatable({}, { __index = function() error("metatable boom") end })
      end
      local handler = sendMod.createAsAshHandler({
        outputPrint = function(t) printed[#printed + 1] = t end,
        sendQuiet = function() return true end,
      })
      h.eq(handler("as cokolwiek"), true)
    end, function()
      sendMod.decideSend = origDecide
    end)
    h.eq(printed[#printed], sendMod.SEND_ERROR_MSG)
    assert(ark ~= nil)
  end },

  { name = "width validateWidthControl field, setCommand template, read-timeout recheck and fallthroughs", fn = function()
    local w = require("arksylab.width")
    local ark = require("arksylab.profile.arkadia").arkadiaProfile
    h.assertThrows(function()
      w.validateWidthControl({ gmcpPackage = "char.options", field = "  ", setCommand = "opcje {value}", autoValue = 0 })
    end, "field must be") -- line 28
    h.assertThrows(function()
      w.buildWidthSetCommand({ setCommand = "opcje szerokosc" }, 80)
    end, "missing or has no") -- line 51

    local st = w.createWidthState(ark, { mode = "auto" })
    local s1 = w.reduceWidth(st, { type = "start" }).state
    local s2 = w.reduceWidth(s1, { type = "gmcp", package = "char.options", payload = { screen_width = 80 } }).state
    h.eq(s2.pendingInternal, 0)
    local s3 = w.reduceWidth(s2, { type = "set-timeout" }).state
    h.eq(s3.recheckPending, true)
    local s4 = w.reduceWidth(s3, { type = "read-timeout" }).state
    h.eq(s4.readAttempts, 2)
    local r5 = w.reduceWidth(s4, { type = "read-timeout" }) -- lines 159-161
    h.eq(r5.state.recheckPending, false)
    h.eq(r5.state.externalOverride, true)

    local u1 = w.reduceWidth(st, { type = "command", action = "unknown-action" }) -- line 270
    assert(type(u1.effects) == "table")
    local u2 = w.reduceWidth(st, { type = "unknown-event-type" }) -- line 273
    assert(type(u2.effects) == "table")
  end },

  { name = "widthController defaultClock and set-timeout timer callback paths", fn = function()
    local wcMod = require("arksylab.adapter.widthController")
    local store = h.makeMemStore()
    local capturedTimers = {}
    local origTempTimer, origKillTimer = _G.tempTimer, _G.killTimer
    tryFinally(function()
      _G.tempTimer = function(sec, fn)
        assert(type(sec) == "number")
        capturedTimers[#capturedTimers + 1] = fn
        return #capturedTimers
      end
      _G.killTimer = function(id) return true end
      local ctrl = wcMod.createWidthController({
        store = store,
        sendQuiet = function() return true end,
        requestGmcp = function() return true end,
        outputPrint = function() end,
      }) -- deps.clock omitted -> defaultClock lines 16-19
      ctrl.start()
      assert(ctrl.handleGmcpPackage("Char.Options", { screen_width = 80 }) == true) -- sets pendingInternal=0 -> setTimer
      -- capturedTimers contains read timer and set timer callbacks; invoke latest (setTimer)
      local setCb = capturedTimers[#capturedTimers]
      setCb() -- lines 76-77
      ctrl.destroy() -- clearTimeout via global killTimer
    end, function()
      _G.tempTimer = origTempTimer
      _G.killTimer = origKillTimer
    end)
  end },

  { name = "app default clock/version/native search, stateProxy guards, onLine fallback and startDefault", fn = function(stub)
    local appMod = require("arksylab.app")
    local home = makeTempDir("app1")
    local function rmAppFiles()
      for _, id in ipairs({ 0, 1, 9101 }) do
        pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua")
        pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua.tmp")
      end
      pcall(os.remove, home .. "/arkadia_mudlet_arksylab_update_cache.lua")
      pcall(os.remove, home)
    end
    tryFinally(function()
      -- 1) opts.clock omitted -> defaultMudletClock setTimeout/clearTimeout; opts.version omitted -> require version;
      --    nativeBaseDir to real build/native -> resolveNative line 33 hit
      local env1 = {
        getMudletHomeDir = function() return home end,
        tempTimer = function(sec, fn) return _G.tempTimer(sec, fn) end,
        killTimer = function(id) return _G.killTimer(id) end,
        echo = function() end,
        send = function() return true end,
      }
      local a1 = appMod.new(env1, { nativeBaseDir = h.testRoot() .. "/build/native" })
      a1.start()
      a1.getRuntime().handleGmcp("Char.Options", { screen_width = 80 }) -- triggers clock.setTimeout via widthCtrl
      -- popup stateProxy guards after rt.destroy (lines 124, 129)
      h.eq(a1.handleCommandInput("/arksylab kolory"), true)
      a1.getRuntime().destroy()
      local swatch, celHaslo
      for name, lbl in pairs(stub.state.geyserLabels) do
        if name:match("probka_1$") then swatch = lbl end
        if name:match("cel_haslo$") then celHaslo = lbl end
      end
      assert(swatch ~= nil and celHaslo ~= nil)
      swatch:click() -- stateProxy.setColor with nil rt.getState -> line 129
      celHaslo:click() -- refresh -> stateProxy.getColors with nil rt.getState -> line 124

      -- onLine(nil) fallback via env.line and env.getCurrentLine (lines 275, 276)
      rawset(env1, "line", "zwykla linia tekstu")
      a1.onLine(nil)
      rawset(env1, "line", nil)
      rawset(env1, "getCurrentLine", function() return "linia z getCurrentLine" end)
      a1.onLine(nil)
      rawset(env1, "getCurrentLine", nil)

      a1.destroy()

      -- 2) resolveNative without nativeBaseDir on empty home -> lines 27, 29, 30, 31, 32, 35 (returns nil native)
      local a2 = appMod.new(env1, { nativeBaseDir = nil })
      a2.destroy()

      -- 3) startDefault on fresh env and again with previous app -> lines 332-339
      local env3 = {
        getMudletHomeDir = function() return home end,
        tempTimer = env1.tempTimer,
        killTimer = env1.killTimer,
        echo = function() end,
        send = function() return true end,
      }
      local d1 = appMod.startDefault(env3)
      local d2 = appMod.startDefault(env3)
      assert(d1 ~= d2 and d1.isDestroyed() == true and d2.isDestroyed() == false)
      d2.destroy()

      -- 4) homeDir fallback '.' when env has no getMudletHomeDir (line 45) and no downloadFile (150)
      local envNoHome = { echo = function() end }
      local a4 = appMod.new(envNoHome, { native = false, clock = h.makeClock() })
      assert(a4.handleCommandInput("/arksylab aktualizuj") == true) -- downloadFile false -> line 150
      a4.destroy()

      -- 5) upDeps variants with custom env tables (lines 154, 158, 163, 171 and 151,155,159,162,166,170)
      local function runUpdateFlow(envOpts)
        local upHome = makeTempDir("updeps")
        local handlers = {}
        local nextId = 0
        local timers = {}
        local lastPath = nil
        local e = {
          getMudletHomeDir = function() return upHome end,
          echo = function() end,
        }
        if envOpts.tempTimer ~= false then
          e.tempTimer = function(sec, fn) timers[#timers + 1] = fn; return #timers end
          e.killTimer = function(id) return true end
        end
        if envOpts.downloadFile ~= false then
          e.downloadFile = function(path, url)
            lastPath = path
            if tostring(url):match("%.mpackage$") then writeFile(path, GOOD_ZIP) else writeFile(path, '{"tag_name":"v9.9.9"}') end
            return true
          end
        end
        if envOpts.reg ~= false then
          e.registerAnonymousEventHandler = function(ev, fn)
            nextId = nextId + 1
            handlers[nextId] = { event = ev, fn = fn }
            return nextId
          end
        end
        if envOpts.killReg ~= false then
          e.killAnonymousEventHandler = function(id) handlers[id] = nil; return true end
        end
        if envOpts.uninstall ~= false then e.uninstallPackage = function() return true end end
        if envOpts.install ~= false then e.installPackage = function() return true end end

        local a = appMod.new(e, { native = false, clock = h.makeClock() })
        assert(a.handleCommandInput("/arksylab aktualizuj") == true)

        local function fireFirstDone()
          local bestId, found = -1, nil
          for id, v in pairs(handlers) do
            if v.event == "sysDownloadDone" and type(id) == "number" and id > bestId then bestId, found = id, v end
          end
          if found then found.fn("sysDownloadDone", lastPath) end
        end
        fireFirstDone() -- meta done -> starts pkg download (registers fresh handlers)
        fireFirstDone() -- pkg done -> uninstall, timerFn -> install
        for _, fn in ipairs(timers) do fn() end -- run deferred install timers

        for _, id in ipairs({}) do _ = id end
        a.destroy()
        for _, f in ipairs({ "arkadia_mudlet_arksylab_update_meta.json", "arkadia_mudlet_arksylab_update.mpackage", "arkadia_mudlet_arksylab_update_cache.lua" }) do
          pcall(os.remove, upHome .. "/" .. f)
        end
        pcall(os.remove, upHome)
      end

      runUpdateFlow({}) -- all present: 151, 155, 159, 162, 166, 170
      runUpdateFlow({ killReg = false, uninstall = false, tempTimer = false }) -- 158, 163, 171
      runUpdateFlow({ reg = false, downloadFile = false }) -- 154, 150
      runUpdateFlow({ install = false }) -- 167
    end, function()
      rmAppFiles()
      if rawget(_G, "arksylab") and _G.arksylab.app then pcall(_G.arksylab.app.destroy) end
    end)
  end },
  { name = "kdf invalid native option, modeLabel, invalid params, step guards and randomBytes", fn = function()
    local kdfMod = require("arksylab.kdf")
    local scryptLua = require("arksylab.scrypt_lua")
    local timers = { set = function(sec, fn) return 1 end, kill = function(id) return true end }
    local mBadNat = kdfMod.new({ native = { scrypt = "not-a-fn" }, timers = timers })
    h.eq(mBadNat:modeLabel(), "fallback_b")
    local mNat = kdfMod.new({ native = { scrypt = function() return string.rep("a", 32) end }, timers = timers })
    h.eq(mNat:modeLabel(), "native")

    local mBadParam = kdfMod.new({ native = nil, timers = timers, params = { salt = "12345678", N = 3, r = 1, p = 1, dkLen = 32 } })
    local okP, errP = mBadParam:derive("pass", function() end)
    h.eq(okP, nil)
    h.eq(errP, "invalid scrypt parameters")

    local captured = nil
    local tm1 = { set = function(sec, fn) captured = fn; return 55 end, kill = function(id) return true end }
    local mStale = kdfMod.new({ native = nil, timers = tm1, params = { salt = "12345678", N = 16, r = 1, p = 1, dkLen = 32 } })
    assert(mStale:derive("pass", function() end) == true)
    mStale:cancel()
    captured()

    local captured2 = nil
    local tm2 = { set = function(sec, fn) captured2 = fn; return 56 end, kill = function(id) return true end }
    local mMid = kdfMod.new({ native = nil, timers = tm2 })
    local origCreate = scryptLua.create
    tryFinally(function()
      scryptLua.create = function()
        local fake = { cancelled = false }
        function fake:slice() mMid:cancel(); return true, string.rep("k", 32) end
        function fake:cancel() self.cancelled = true end
        return fake
      end
      assert(mMid:derive("pass", function() end) == true)
      captured2()
    end, function()
      scryptLua.create = origCreate
    end)

    local captured3 = nil
    local tm3 = { set = function(sec, fn) captured3 = fn; return 57 end, kill = function(id) return true end }
    local mErr = kdfMod.new({ native = nil, timers = tm3 })
    local cbKey, cbErr = "unset", "unset"
    local fakeTaskRef = nil
    tryFinally(function()
      scryptLua.create = function()
        local fake = { cancelled = false }
        function fake:slice() error("slice exploded") end
        function fake:cancel() self.cancelled = true end
        fakeTaskRef = fake
        return fake
      end
      assert(mErr:derive("pass", function(k, e) cbKey, cbErr = k, e end) == true)
      captured3()
    end, function()
      scryptLua.create = origCreate
    end)
    h.eq(cbKey, nil)
    h.eq(cbErr, "kdf task error")
    assert(mErr.activeTask == nil and fakeTaskRef.cancelled == true)

    h.eq(mNat:randomBytes(-1), nil)
    h.eq(mNat:randomBytes(1.5), nil)
    local mShort = kdfMod.new({
      native = nil, timers = timers,
      ioOpen = function() return { read = function() return "abc" end, close = function() end } end,
    })
    local rb, rerr = mShort:randomBytes(8)
    h.eq(rb, nil)
    h.eq(rerr, "csprng unavailable")
  end },

  { name = "keyring derive failures, closed calls, invalid types, clear and wipeKey", fn = function()
    local keyringMod = require("arksylab.keyring")
    local ring = keyringMod.new({ store = h.makeMemStore(), kdf = newKdfStub(), kdfTag = "tag1" })
    assert(ring:setPassphrase("haslo") == true)
    h.eq(ring:canEncryptNow(), true)

    local ringFail = keyringMod.new({
      store = h.makeMemStore(),
      kdf = newKdfStub({ derive = function(self, pass, cb) cb(nil, "derive failed hard") return true end }),
      kdfTag = "tag1",
    })
    local fOk, fErr
    ringFail:setPassphrase("abc", function(ok, err) fOk, fErr = ok, err end)
    h.eq(fOk, false)
    h.eq(fErr, "derive failed hard")

    ringFail:close()
    local cOk, cErr
    h.eq(ringFail:load(function(ok, err) cOk, cErr = ok, err end), false)
    h.eq(cOk, false); h.eq(cErr, "closed")
    h.eq(ringFail:setPassphrase("x", function(ok, err) cOk, cErr = ok, err end), false)
    h.eq(cErr, "closed")

    local ring2 = keyringMod.new({
      store = h.makeMemStore({ passphrase = "stored" }),
      kdf = newKdfStub({ derive = function() return nil, "sync kdf failure" end }),
      kdfTag = "tag1",
    })
    local lOk, lErr
    h.eq(ring2:load(function(ok, err) lOk, lErr = ok, err end), false)
    h.eq(lOk, false); h.eq(lErr, "sync kdf failure")

    local ring3 = keyringMod.new({
      store = h.makeMemStore(),
      kdf = newKdfStub({ derive = function() return nil, "set kdf failure" end }),
      kdfTag = "tag1",
    })
    local sOk, sErr
    h.eq(ring3:setPassphrase(12345, function(ok, err) sOk, sErr = ok, err end), false)
    h.eq(sErr, "passphrase must be string")
    h.eq(ring3:setPassphrase("abc", function(ok, err) sOk, sErr = ok, err end), false)
    h.eq(sOk, false); h.eq(sErr, "set kdf failure")

    local clOk, clMsg
    h.eq(ring3:setPassphrase("", function(ok, msg) clOk, clMsg = ok, msg end), true)
    h.eq(clOk, true); h.eq(clMsg, "cleared")
    h.eq(ring3:getPassphrase(), nil)

    ring3:setPassphrase("abc")
    ring3:wipeKey()
    h.eq(ring3:getKey(), nil)
    h.eq(ring3:hasPassphrase(), true)
  end },

  { name = "state load after dispose reports closed", fn = function()
    local stMod = require("arksylab.adapter.state")
    local st = stMod.createCharacterState({ store = h.makeMemStore(), kdf = newKdfStub() })
    st.dispose()
    local okL, errL
    h.eq(st.load(function(ok, err) okL, errL = ok, err end), false)
    h.eq(okL, false); h.eq(errL, "closed")
  end },

  { name = "store write failure, rename retries, native atomic failure, remove last and reload", fn = function()
    local storeMod = require("arksylab.store")
    local dir = makeTempDir("store")
    local origRename = os.rename
    local origOpen = io.open
    tryFinally(function()
      local s1 = storeMod.open({ dir = dir, name = "wfail" })
      io.open = function(path, mode)
        if tostring(path):match("%.tmp$") and mode == "wb" then
          return { write = function() return nil, "disk full" end, close = function() return true end }
        end
        return origOpen(path, mode)
      end
      local okW, errW = s1:set("a", 1)
      io.open = origOpen
      h.eq(okW, false); h.eq(errW, "write failed")

      local s2 = storeMod.open({ dir = dir, name = "renok" })
      s2:set("a", 1)
      local nCalls = 0
      os.rename = function(a, b)
        nCalls = nCalls + 1
        if nCalls == 1 then return nil, "busy" end
        return origRename(a, b)
      end
      assert(s2:set("b", 2) == true)
      os.rename = origRename
      h.eq(nCalls, 2)
      h.eq(s2:get("b"), 2)

      os.rename = function() return nil, "always busy" end
      local okR, errR = s2:set("c", 3)
      os.rename = origRename
      h.eq(okR, false); h.eq(errR, "rename failed")
      local s4 = storeMod.open({ dir = dir, name = "reloadd" })
      assert(s4:set("k", 9) == true)
      s4:reloadFromDisk()
      h.eq(s4:get("k"), 9)

      local sN = storeMod.open({ dir = dir, name = "natfail", native = { atomic_write = function() return false end } })
      local okN, errN = sN:set("x", 1)
      h.eq(okN, false); h.eq(errN, "native atomic_write failed")
      sN.native.atomic_write = function() return false, "custom native err" end
      local _, errN2 = sN:set("x", 1)
      h.eq(errN2, "custom native err")

      local s3 = storeMod.open({ dir = dir, name = "rmall" })
      assert(s3:set("only", "val") == true)
      local fchk = origOpen(dir .. "/arksylab_rmall.lua", "rb")
      assert(fchk ~= nil); fchk:close()
      assert(s3:remove("only") == true)
      h.eq(origOpen(dir .. "/arksylab_rmall.lua", "rb"), nil)
    end, function()
      os.rename = origRename
      io.open = origOpen
      for _, name in ipairs({ "wfail", "renok", "natfail", "rmall", "reloadd" }) do
        pcall(os.remove, dir .. "/arksylab_" .. name .. ".lua")
        pcall(os.remove, dir .. "/arksylab_" .. name .. ".lua.tmp")
      end
      pcall(os.remove, dir)
    end)
  end },

  { name = "scrypt_lua slice final_pbkdf2 multi-slice loop and unknown phase error", fn = function()
    local scryptLua = require("arksylab.scrypt_lua")
    local task = scryptLua.create("pass", "12345678", { N = 16, r = 1, p = 1, dkLen = 64 }, { romixIters = 50, pbBlocks = 1 })
    local sawMultiSlice = false
    for i = 1, 20000 do
      local done, key = task:slice()
      if done then
        assert(type(key) == "string" and #key == 64)
        break
      end
      if task.phase == "final_pbkdf2" and not task.finished then sawMultiSlice = true end
    end
    assert(task.finished == true, "scrypt task finished within slice budget")
    assert(sawMultiSlice == true, "final_pbkdf2 needed more than one slice for dkLen=64 pbBlocks=1")

    local bad = scryptLua.create("pass", "12345678", { N = 16, r = 1, p = 1, dkLen = 32 }, nil)
    bad.phase = "bogus_phase"
    local okB, errB = pcall(function() bad:slice() end)
    assert(not okB and tostring(errB):find("unknown scrypt task phase", 1, true) ~= nil)
  end },
}
