local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

return {
  { name = "pin metadata, version, commit and padding value", fn = function()
    local g = require("arksylab.gen_data")
    eq(g.libraryVersion, "1.3.0", "libraryVersion")
    eq(g.pinCommit, "43d8e1ca8f8389f79d0568fc621c944ba6946368", "pinCommit")
    eq(g.paddingValue, 63, "paddingValue")
  end },

  { name = "8 dialect tables, 64 syllables each, consistent lookup maps", fn = function()
    local g = require("arksylab.gen_data")
    assert(type(g.dialects) == "table", "dialects must be a table")
    eq(#g.dialects, 8, "dialects length")
    local expectedKeys = { "human", "elf", "gnome", "dwarf", "halfelf", "ogre", "halfling", "mutant" }
    local expectedPl = { "czlowiek", "elf", "gnom", "krasnolud", "polelf", "ogr", "halfling", "mutant" }
    for i = 1, 8 do
      local d = g.dialects[i]
      eq(d.id, i - 1, "id at position " .. i)
      eq(d.key, expectedKeys[i], "key")
      eq(d.plCode, expectedPl[i], "plCode")
      eq(#d.syllables, 64, "64 syllables")
      assert(type(g.byId) == "table" and type(g.byKey) == "table" and type(g.byPlCode) == "table", "lookup maps required")
      eq(g.byId[i - 1], d, "byId reference")
      eq(g.byKey[d.key], d, "byKey reference")
      eq(g.byPlCode[d.plCode], d, "byPlCode reference")
      eq(g.profile.dialectNames[d.key], d.plCode, "dialectNames consistency")
      eq(g.profile.raceToDialectKey[d.plCode], d.key, "raceToDialectKey consistency")
      for j = 1, 64 do
        local s = d.syllables[j]
        assert(type(s) == "string" and s:match("^[a-z]+$") ~= nil, "syllable lowercase letters: " .. tostring(s))
      end
    end
  end },

  { name = "union has 100 sorted unique syllables matching table union", fn = function()
    local g = require("arksylab.gen_data")
    assert(type(g.union) == "table", "union must be a table")
    eq(#g.union, 100, "union length")
    local fromTables = {}
    for _, d in ipairs(g.dialects) do
      for _, s in ipairs(d.syllables) do fromTables[s] = true end
    end
    local countSet = 0
    for _ in pairs(fromTables) do countSet = countSet + 1 end
    eq(countSet, 100, "set count")
    for i, s in ipairs(g.union) do
      eq(fromTables[s], true, "union entry present in tables")
      if i > 1 then assert(g.union[i - 1] < s, "union sorted strictly") end
    end
  end },

  { name = "dwarf and ogre sets share 63 syllables with distinct du and hy markers", fn = function()
    local g = require("arksylab.gen_data")
    assert(type(g.byKey) == "table" and type(g.byKey.dwarf) == "table" and type(g.byKey.ogre) == "table", "byKey dwarf/ogre tables required")
    local dwarf, ogre = g.byKey.dwarf, g.byKey.ogre
    local setO = {}
    for _, s in ipairs(ogre.syllables) do setO[s] = true end
    local shared = 0
    for _, s in ipairs(dwarf.syllables) do
      if setO[s] then shared = shared + 1 end
    end
    eq(shared, 63, "set overlap 63 syllables")
    local hasDwarfOnly, hasOgreOnly = false, false
    for _, s in ipairs(dwarf.syllables) do if s == "du" then hasDwarfOnly = true end end
    for _, s in ipairs(ogre.syllables) do if s == "hy" then hasOgreOnly = true end end
    eq(hasDwarfOnly, true, "dwarf unique syllable du")
    eq(hasOgreOnly, true, "ogre unique syllable hy")
    assert(not setO["du"], "du absent from ogre")
    local setD = {}
    for _, s in ipairs(dwarf.syllables) do setD[s] = true end
    assert(not setD["hy"], "hy absent from dwarf")
  end },

  { name = "profile and kdf and frame constants match pinned protocol", fn = function()
    local g = require("arksylab.gen_data")
    assert(type(g.profile) == "table" and type(g.kdf) == "table" and type(g.frame) == "table", "profile/kdf/frame tables required")
    local p = g.profile
    eq(p.command, "/arksylab")
    eq(p.locale, "pl")
    eq(p.fallbackDialectKey, "human")
    eq(p.maxWireChars, 3736)
    assert(type(p.widthControl) == "table" and type(p.charInfoSource) == "table" and type(p.defaultColors) == "table" and type(p.sendPrefixes) == "table" and type(p.markers) == "table", "nested profile tables required")
    eq(p.defaultColors.open, "#35c4ff")
    eq(p.defaultColors.keyed, "#b48cff")
    eq(p.sendPrefixes.open, "as")
    eq(p.sendPrefixes.keyed, "ash")
    eq(p.markers.open, "w ArkSylab:")
    eq(p.markers.keyed, "w ArkSylab (haslo):")
    eq(p.charInfoSource.type, "gmcp")
    eq(p.charInfoSource.request, "char.info")
    eq(p.widthControl.gmcpPackage, "char.options")
    eq(p.widthControl.field, "screen_width")
    eq(p.widthControl.request, "char.options")
    eq(p.widthControl.setCommand, "opcje szerokosc {value}")
    eq(p.widthControl.autoValue, 0)
    eq(#p.carrierCommands, 7)
    eq(#p.adverbCarriers, 3)
    eq(p.adverbCarriers[1], "ppowiedz")
    eq(p.adverbCarriers[2], "pkrzyknij")
    eq(#p.adverbs, 1274)
    eq(p.adverbMinAbbrLength, 3)
    eq(p.adverbNoneToken, ".")

    eq(g.kdf.salt, "arksylab-js:v1-scrypt-salt")
    eq(g.kdf.N, 32768)
    eq(g.kdf.r, 8)
    eq(g.kdf.p, 1)
    eq(g.kdf.dkLen, 32)
    eq(g.kdf.tag, "arksylab-scrypt:v1:N=32768,r=8,p=1,dk=32")

    eq(g.frame.version, 1)
    eq(g.frame.dialectCount, 8)
    eq(g.frame.crc8Poly, 7)
    eq(g.frame.maxWireChars, 3736)
    eq(g.frame.maxFrameBytes, 1245)
    eq(g.frame.maxContentOpen, 1241)
    eq(g.frame.maxContentKeyed, 1214)
  end },
}
