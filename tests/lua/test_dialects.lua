local h = require("test_helpers")

local function loadRaw()
  return h.readJson(h.testRoot() .. "/tests/vectors/dialects.json")
end

return {
  { name = "dialects.json schema and key set", fn = function()
    local raw = loadRaw()
    h.eq(raw.schemaVersion, 1)
    h.eq(raw.vowels, "aeiouy")
    local sortedExpected = { "dwarf", "elf", "gnome", "halfelf", "halfling", "human", "mutant", "ogre" }
    local keys = {}
    for k in pairs(raw.dialects) do keys[#keys + 1] = k end
    table.sort(keys)
    h.deepEq(keys, sortedExpected)
  end },

  { name = "8 tables, ids 0-7 unique, plCodes unique", fn = function()
    local raw = loadRaw()
    local ids, pls = {}, {}
    local idCount = 0
    for _, d in pairs(raw.dialects) do
      idCount = idCount + 1
      ids[d.id] = true
      assert(not pls[d.plCode], "duplicate plCode " .. d.plCode)
      pls[d.plCode] = true
      assert(d.plCode:match("^[a-z]+$"))
    end
    h.eq(idCount, 8)
    for i = 0, 7 do assert(ids[i], "missing id " .. i) end
    h.eq(h.countFields(pls), 8)
  end },

  { name = "every table: 64 unique CV syllables, ascii, no letter c", fn = function()
    local raw = loadRaw()
    local vowels = { a = true, e = true, i = true, o = true, u = true, y = true }
    for key, d in pairs(raw.dialects) do
      h.eq(#d.syllables, 64, key)
      local seen = {}
      for _, s in ipairs(d.syllables) do
        assert(not seen[s], key .. " duplicate syllable")
        seen[s] = true
        assert(s:match("^[a-z][a-z]$"), key .. "/" .. s)
        assert(not s:find("c", 1, true), key .. "/" .. s)
        assert(vowels[s:sub(2, 2)], key .. "/" .. s .. " is not CV")
        assert(not vowels[s:sub(1, 1)], key .. "/" .. s .. " double vowel")
      end
    end
  end },

  { name = "the union of all tables is exactly 100 syllables", fn = function()
    local raw = loadRaw()
    local set = {}
    for _, d in pairs(raw.dialects) do
      for _, s in ipairs(d.syllables) do set[s] = true end
    end
    h.eq(h.countFields(set), 100)
  end },

  { name = "content control: no banned products of 2 or 3 syllables per table", fn = function()
    local raw = loadRaw()
    -- Constructed via concatenation so source files carry no plain banned strings.
    local banned = {
      "ci" .. "pa", "du" .. "pa", "je" .. "b", "su" .. "ka",
      "ci" .. "ota", "ku" .. "pa", "cy" .. "cki", "ge" .. "j",
    }
    for key, d in pairs(raw.dialects) do
      local syl = d.syllables
      -- 2-syllable products
      for i = 1, #syl do
        local a = syl[i]
        for j = 1, #syl do
          local ab = a .. syl[j]
          for _, b in ipairs(banned) do
            assert(ab:find(b, 1, true) == nil, key .. " contains banned product")
          end
          for k = 1, #syl do
            local abc = ab .. syl[k]
            for _, b2 in ipairs(banned) do
              assert(abc:find(b2, 1, true) == nil, key .. " contains banned triple product")
            end
          end
        end
      end
    end
  end },
}
