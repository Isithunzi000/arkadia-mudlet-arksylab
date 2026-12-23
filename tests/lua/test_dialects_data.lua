local s = require("arksylab.syllables")
local idx = require("arksylab.index")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

return {
  { name = "bundled gen_data syllables match committed vectors/dialects.json (byte-level generator sync checked in Node)", fn = function()
    local gd = require("arksylab.gen_data")
    local raw = h.readJson(h.testRoot() .. "/tests/vectors/dialects.json")
    h.eq(gd.paddingValue, 63)
    h.eq(gd.libraryVersion, "1.2.0")
    for id = 0, 7 do
      local found = nil
      for _, d in ipairs(gd.dialects) do if d.id == id then found = d end end
      assert(found ~= nil)
      local fromRaw = raw.dialects[found.key]
      h.eq(found.id, fromRaw.id)
      h.eq(found.plCode, fromRaw.plCode)
      h.deepEq(found.syllables, fromRaw.syllables)
    end
  end },

  { name = "bundled dialect tables equal loadDialects on vectors/dialects.json", fn = function()
    local bundled = s.loadDefaultDialects()
    local fromFile = s.loadDialects(h.readJson(h.testRoot() .. "/tests/vectors/dialects.json"))
    h.eq(h.countFields(bundled.byId), h.countFields(fromFile.byId))
    h.eq(h.countFields(bundled.union), h.countFields(fromFile.union))
    for id = 0, 7 do
      h.deepEq(bundled.byId[id].syllables, fromFile.byId[id].syllables)
      h.eq(bundled.byId[id].key, fromFile.byId[id].key)
      h.eq(bundled.byId[id].plCode, fromFile.byId[id].plCode)
    end
  end },

  { name = "a codec built purely from bundled defaults round-trips (consumer case)", fn = function()
    local codec = idx.createCodec({ tables = s.loadDefaultDialects(), profile = ark })
    local key = h.deriveKeyNative("bundle-test-pass")
    for _, mode in ipairs({ "open", "keyed" }) do
      local k = (mode == "keyed") and key or nil
      local enc = codec.encodeForSend("Bundled tables work.", { mode = mode, dialectId = 3, key = k, rng = h.rngSeq(55) })
      local res = codec.processLine("Ktos mowi: " .. enc.wire, { key = k, defaultDialectId = 0 })
      h.eq(res.matched, true)
      h.eq(res.content, "Bundled tables work.")
    end
  end },

  { name = "bundled gen_data.lua is pure ASCII and contains no non-deterministic calls", fn = function()
    local raw = h.readFileBytes(h.testRoot() .. "/src/arksylab/gen_data.lua")
    assert(type(raw) == "string" and #raw > 1000)
    for i = 1, #raw do assert(string.byte(raw, i) < 128, "non-ascii byte in gen_data.lua") end
    assert(not raw:find("os.time", 1, true))
    assert(not raw:find("os.clock", 1, true))
    assert(not raw:find("math.random", 1, true))
    assert(not raw:find("Date(", 1, true))
  end },
}
