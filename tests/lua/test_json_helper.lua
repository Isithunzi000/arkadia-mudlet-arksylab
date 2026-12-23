local json = require("json_helper")
local h = require("test_helpers")

return {
  { name = "decode scalars, nested arrays/objects, numbers and whitespace", fn = function()
    local v, err = json.decode('  { "a": [1, -2, 0, 1.5, 2.5e2, -3.25E-2], "b": {"x": true, "y": false}, "s": "ok" }  ')
    h.eq(err, nil)
    assert(type(v) == "table")
    h.deepEq(v.a, { 1, -2, 0, 1.5, 250, -0.0325 })
    h.deepEq(v.b, { x = true, y = false })
    h.eq(v.s, "ok")
    local t = json.decode("[true, false, null]")
    h.eq(t[1], true)
    h.eq(t[2], false)
    h.eq(t[3], json.NULL)
  end },

  { name = "decode string escapes, unicode BMP and surrogate pairs to UTF-8", fn = function()
    local v = json.decode('"a\\"b\\\\c\\/d\\b\\f\\n\\r\\t"')
    h.eq(v, 'a"b\\c/d' .. string.char(8, 12, 10, 13, 9))
    h.eq(json.decode('"\\u0041\\u0105\\u017c"'), "A" .. string.char(0xc4, 0x85, 0xc5, 0xbc))
    h.eq(json.decode('"\\uD83D\\uDE00"'), string.char(0xf0, 0x9f, 0x98, 0x80))
    h.eq(json.decode('"\\u0000"'), "\0")
  end },

  { name = "decode rejects malformed JSON strictly", fn = function()
    local bad = {
      '{"a":1,}', '[1,]', "{'a':1}", '{a:1}', '{"a":}', '', '   ', 'tru', 'true false',
      '01', '-', '1.', '.5', '+1', 'NaN', 'Infinity', '1e', '1e+', '0x10',
      '"unterminated', '"bad\\x20"', '"bad\\u12g4"', '"lone\\uD800"', '"lone\\uDC00"',
      '"ctrl' .. string.char(1) .. '"', '"newline\ninside"',
    }
    for _, s in ipairs(bad) do
      local okCall, val = pcall(json.decode, s)
      assert(not okCall or val == nil, "expected decode failure for: " .. string.format("%q", s))
    end
    local okDeep, valDeep = pcall(json.decode, string.rep("[", 200) .. "1" .. string.rep("]", 200))
    assert(not okDeep or valDeep == nil, "expected deep nesting to be rejected")
  end },

  { name = "decode pinned dialects.json and golden.json and re-encode consistently", fn = function()
    local root = h.testRoot()
    local d = h.readJson(root .. "/tests/vectors/dialects.json")
    h.eq(d.schemaVersion, 1)
    h.eq(d.vowels, "aeiouy")
    h.eq(h.countFields(d.dialects), 8)
    local keys = {}
    for k in pairs(d.dialects) do keys[#keys + 1] = k end
    table.sort(keys)
    h.deepEq(keys, { "dwarf", "elf", "gnome", "halfelf", "halfling", "human", "mutant", "ogre" })
    for _, k in ipairs(keys) do h.eq(#d.dialects[k].syllables, 64) end

    local g = h.readJson(root .. "/tests/vectors/golden.json")
    h.eq(g.schemaVersion, 1)
    h.eq(g.passphrase, "vector-passphrase")
    h.eq(#g.vectors, 98)
    local re = json.decode(json.encode(d))
    h.deepEq(re, d)
    local re2 = json.decode(json.encode(g))
    h.deepEq(re2, g)
  end },

  { name = "test_helpers deepEq, assertThrows, freezeTable and rngSeq work", fn = function()
    h.deepEq({ a = 1, b = { 2, 3 } }, { a = 1, b = { 2, 3 } })
    assert(not h.deepEquals({ 1, 2 }, { 2, 1 }))
    h.assertThrows(function() error("boom: content too large") end, "too large")
    h.assertThrows(function() assert(false, "nope") end)
    local frozen = h.freezeTable({ mode = "auto", inner = { 1 } })
    h.eq(frozen.mode, "auto")
    h.eq(frozen.inner[1], 1)
    assert(not pcall(function() frozen.mode = "off" end))
    assert(not pcall(function() frozen.inner[1] = 9 end))
    assert(not pcall(function() frozen.newKey = 1 end))
    local r = h.rngSeq(42)
    h.eq(h.binToHex(r(8)), "28ac03c0c4b6d8ae")
  end },
}
