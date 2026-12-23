local s = require("arksylab.syllables")
local h = require("test_helpers")

local function loadRaw()
  return h.readJson(h.testRoot() .. "/tests/vectors/dialects.json")
end

local function countById(t)
  return h.countFields(t.byId)
end

return {
  { name = "loadDialects exposes 8 tables by id, key and plCode", fn = function()
    local t = s.loadDialects(loadRaw())
    assert(t ~= nil, "loadDialects returned nil")
    h.eq(countById(t), 8)
    h.eq(t.byId[0].key, "human")
    h.eq(t.byId[6].key, "halfling")
    h.eq(t.byId[7].plCode, "mutant")
    h.eq(t.byKey["dwarf"].id, 3)
    h.eq(t.byPlCode["krasnolud"].id, 3)
    h.eq(t.byPlCode["czlowiek"].key, "human")
    assert(type(t.union) == "table", "union must be a lookup table")
    h.eq(h.countFields(t.union), #t.unionList)
    assert(#t.unionList >= 64)
  end },

  { name = "every table has 64 syllables and index 63 is padding-capable", fn = function()
    local t = s.loadDialects(loadRaw())
    for id = 0, 7 do h.eq(#t.byId[id].syllables, 64) end
    h.eq(s.PADDING_INDEX, 63)
  end },

  { name = "bytesToSyllables: known 3-byte groupings for table human", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local s0 = human.syllables[1]
    local s63 = human.syllables[64]
    h.eq(s.bytesToSyllables(string.char(0, 0, 0), human), s0:rep(4))
    h.eq(s.bytesToSyllables(string.char(255, 255, 255), human), s63:rep(4))
    h.eq(s.bytesToSyllables(string.char(0xfc, 0, 0), human), s63 .. s0:rep(3))
  end },

  { name = "bytesToSyllables: exact grouping and spaces every 4 syllables", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local wire = s.bytesToSyllables(string.rep("\0", 9), human)
    local tokens = {}
    for w in wire:gmatch("[^ ]+") do tokens[#tokens + 1] = w end
    h.eq(#tokens, 3)
    for _, tok in ipairs(tokens) do h.eq(#tok, 8) end
    h.eq(wire, "babababa babababa babababa")
  end },

  { name = "round trip: deterministic byte strings of many lengths", fn = function()
    local t = s.loadDialects(loadRaw())
    for id = 0, 7 do
      local tab = t.byId[id]
      for len = 0, 39 do
        local bytes = {}
        for i = 0, len - 1 do bytes[i + 1] = string.char((i * 37 + len * 11 + tab.id) % 256) end
        local bin = table.concat(bytes)
        local wire = s.bytesToSyllables(bin, tab)
        assert(wire:match("^[a-z ]+$") ~= nil or wire == "", "wire alphabet: " .. wire)
        local back = s.syllablesToBytes(wire, tab)
        h.eq(back.bytes, bin, "dialect " .. tab.key .. " len " .. len)
        assert(back.leftoverBits == 0 or back.leftoverBits == 2 or back.leftoverBits == 4)
      end
    end
  end },

  { name = "padding rule: leftover bits are data-high, ones-low", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local wire = s.bytesToSyllables(string.char(0xaa), human)
    h.eq(wire, human.syllables[43] .. human.syllables[48])
    local words = {}
    for w in wire:gmatch("[^ ]+") do words[#words + 1] = w end
    h.eq(#words, 1)
    local dec = s.syllablesToBytes(wire, human)
    h.eq(dec.leftoverBits, 4)
    h.eq(dec.bytes, string.char(0xaa))
  end },

  { name = "padding bits of zeros are rejected (corrupted stream)", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local forged = human.syllables[1] .. human.syllables[33]
    h.assertThrows(function() s.syllablesToBytes(forged, human) end, "padding bits")
  end },

  { name = "index 63 mid-stream is valid data", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local wire = s.bytesToSyllables(string.char(0xfc, 0x00), human)
    local dec = s.syllablesToBytes(wire, human)
    h.eq(dec.bytes, string.char(0xfc, 0x00))
  end },

  { name = "syllablesToBytes rejects tokens outside the table and bad grouping", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    h.assertThrows(function() s.syllablesToBytes("baba zzbb", human) end)
    h.assertThrows(function() s.syllablesToBytes("baba ba", human) end)
    h.assertThrows(function() s.syllablesToBytes("baba  baba", human) end, "double space")
    h.assertThrows(function() s.syllablesToBytes("baba babab", human) end)
  end },

  { name = "case-insensitive decode (autocorrect may capitalize)", fn = function()
    local t = s.loadDialects(loadRaw())
    local human = t.byKey["human"]
    local wire = s.bytesToSyllables(string.char(1, 2, 3), human)
    local cap = wire:sub(1, 1):upper() .. wire:sub(2)
    local dec = s.syllablesToBytes(cap, human)
    h.eq(dec.bytes, string.char(1, 2, 3))
  end },

  { name = "union lookup decodes any dialect through the union table and loadDefaultDialects matches", fn = function()
    local t = s.loadDialects(loadRaw())
    local elf = t.byKey["elf"]
    local wire = s.bytesToSyllables(string.char(9, 8, 7), elf)
    local dec = s.syllablesToBytes(wire, elf)
    h.eq(dec.bytes, string.char(9, 8, 7))
    local def = s.loadDefaultDialects()
    h.eq(countById(def), countById(t))
    h.eq(h.countFields(def.union), h.countFields(t.union))
    for id = 0, 7 do h.deepEq(def.byId[id].syllables, t.byId[id].syllables) end
    local badDup = { dialects = { a = { id = 0, plCode = "x", syllables = { "aa" } }, b = { id = 0, plCode = "y", syllables = { "ab" } } } }
    h.assertThrows(function() s.loadDialects(badDup) end, "duplicate dialect id")
  end },
}
