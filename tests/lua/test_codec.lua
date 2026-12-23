local idx = require("arksylab.index")
local d = require("arksylab.detect")
local s = require("arksylab.syllables")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local function makeCodec()
  return idx.createCodec({ tables = s.loadDefaultDialects(), profile = ark })
end

return {
  { name = "encodeForSend: open mode wire decodes back", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("czesc stary przyjacielu", { mode = "open", dialectId = 0 })
    h.eq(enc.mode, "open")
    h.eq(enc.dialectId, 0)
    assert(not enc.wire:find("  ", 1, true) and enc.wire:sub(1, 1) ~= " " and enc.wire:sub(-1) ~= " ")
    for w in enc.wire:gmatch("[^ ]+") do assert(w:match("^[a-z]+$")) end
    local dec = codec.decodePayload(enc.wire, {})
    assert(dec ~= nil)
    h.eq(dec.text, "czesc stary przyjacielu")
    h.eq(dec.mode, "open")
    h.eq(dec.dialectId, 0)
  end },

  { name = "encodeForSend: keyed mode needs a key, wire decodes with the same key", fn = function()
    local codec = makeCodec()
    local key = h.deriveKeyNative("tajne haslo")
    local enc = codec.encodeForSend("spotkajmy sie u wrota", { mode = "keyed", dialectId = 2, key = key, rng = h.rngSeq(11) })
    local dec = codec.decodePayload(enc.wire, { key = key })
    assert(dec ~= nil)
    h.eq(dec.text, "spotkajmy sie u wrota")
    h.eq(dec.mode, "keyed")
    h.eq(dec.dialectId, 2)
    h.eq(codec.decodePayload(enc.wire, {}), nil)
    h.eq(codec.decodePayload(enc.wire, { key = h.deriveKeyNative("zle haslo") }), nil)
  end },

  { name = "encodeForSend: dialect mismatch decodes via header truth", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("abc", { mode = "open", dialectId = 3 })
    local dec = codec.decodePayload(enc.wire, { defaultDialectId = 0 })
    assert(dec ~= nil)
    h.eq(dec.dialectId, 3)
    h.eq(dec.text, "abc")
  end },

  { name = "encodeForSend: over-limit content refuses", fn = function()
    local codec = makeCodec()
    h.assertThrows(function() codec.encodeForSend(("x"):rep(5000), { mode = "open", dialectId = 0 }) end, "too large")
  end },

  { name = "processLine: foreign open line is replaced, prefix preserved", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("spelnione zadanie", { mode = "open", dialectId = 1 })
    local res = codec.processLine("Woznica mowi do ciebie: " .. enc.wire, {})
    h.eq(res.matched, true)
    h.eq(res.line, "Woznica mowi do ciebie: w ArkSylab dialekt elf: spelnione zadanie")
    h.eq(res.mode, "open")
  end },

  { name = "processLine: keyed line gets the (haslo) marker", fn = function()
    local codec = makeCodec()
    local key = h.deriveKeyNative("haslo dnia")
    local enc = codec.encodeForSend("tajna wiadomosc", { mode = "keyed", dialectId = 5, key = key, rng = h.rngSeq(5) })
    local res = codec.processLine("Jakis mezczyzna szepcze do ciebie: " .. enc.wire, { key = key })
    h.eq(res.matched, true)
    h.eq(res.line, "Jakis mezczyzna szepcze do ciebie: w ArkSylab dialekt ogr (haslo): tajna wiadomosc")
  end },

  { name = "processLine: space-before-colon variant preserved", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("abc", { mode = "open", dialectId = 0 })
    local res = codec.processLine("Kapitan krzyczy : " .. enc.wire, {})
    h.eq(res.line, "Kapitan krzyczy : w ArkSylab dialekt czlowiek: abc")
  end },

  { name = "processLine: recipient prefix inside the payload is skipped", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("do zobaczenia", { mode = "open", dialectId = 4 })
    local res = codec.processLine("Y mowi: do alabaster " .. enc.wire, {})
    h.eq(res.matched, true)
    h.eq(res.line, "Y mowi: w ArkSylab dialekt polelf: do zobaczenia")
    h.eq(res.skipTokens, 2)
  end },

  { name = "processLine: ppowiedz adverb prefix is skipped", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("hej", { mode = "open", dialectId = 0 })
    local res = codec.processLine("Ktos krzyczy wesolo: " .. enc.wire, {})
    h.eq(res.line, "Ktos krzyczy wesolo: w ArkSylab dialekt czlowiek: hej")
  end },

  { name = "processLine: natural speech and foreign protocols pass untouched", fn = function()
    local codec = makeCodec()
    h.deepEq(codec.processLine("Straznik szepcze do ciebie: Nie tu!", {}), { matched = false })
    h.deepEq(codec.processLine("X mowi: 123ABC456DEF7890", {}), { matched = false })
    h.deepEq(codec.processLine("X mowi: \"it's a trap.\"", {}), { matched = false })
  end },

  { name = "processLine: corrupted wire passes untouched", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("nic nie znaczy", { mode = "open", dialectId = 0 })
    local broken = enc.wire:sub(1, #enc.wire - 2) .. "qq"
    h.deepEq(codec.processLine("X mowi: " .. broken, {}), { matched = false })
  end },

  { name = "processLine: keyed line without a key passes untouched", fn = function()
    local codec = makeCodec()
    local key = h.deriveKeyNative("jakies haslo")
    local enc = codec.encodeForSend("zamkniete", { mode = "keyed", dialectId = 0, key = key, rng = h.rngSeq(2) })
    h.deepEq(codec.processLine("X mowi: " .. enc.wire, {}), { matched = false })
  end },

  { name = "processLine: own echo is replaced identically", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("do siebie", { mode = "open", dialectId = 0 })
    local res = codec.processLine("Mowisz: " .. enc.wire, {})
    h.eq(res.matched, true)
    h.eq(res.line, "Mowisz: w ArkSylab dialekt czlowiek: do siebie")
  end },

  { name = "processLine: autocorrected payload (capitalized + dot) still decodes", fn = function()
    local codec = makeCodec()
    local enc = codec.encodeForSend("abc", { mode = "open", dialectId = 0 })
    local ac = enc.wire:sub(1, 1):upper() .. enc.wire:sub(2) .. "."
    local res = codec.processLine("X mowi: " .. ac, {})
    h.eq(res.line, "X mowi: w ArkSylab dialekt czlowiek: abc")
  end },

  { name = "processLine: empty payload lines are ignored", fn = function()
    local codec = makeCodec()
    h.deepEq(codec.processLine("X mowi:", {}), { matched = false })
  end },

  { name = "processLine: open frame decoded with a non-default table matching frame dialectId", fn = function()
    local codec = makeCodec()
    local function textFor(k)
      return "wiadomosc numer " .. k .. " o tresci " .. ((k * 7919) % 100000) .. " znakow " .. string.char(65 + (k % 26))
    end
    for _, k in ipairs({ 176, 186, 196, 264, 297 }) do
      local text = textFor(k)
      local enc = codec.encodeForSend(text, { mode = "open", dialectId = 3 })
      local res = codec.processLine("Mowisz: " .. enc.wire, { defaultDialectId = 5 })
      h.eq(res.matched, true, "k must decode")
      h.eq(res.content, text, "k must decode exact content")
    end
  end },

  { name = "processLine: open mode decodes exact content for all 64 sender/default pairs", fn = function()
    local codec = makeCodec()
    local lens = { 1, 3, 9, 17, 31, 58, 95, 180 }
    local checked = 0
    for di = 0, 7 do
      for ri = 0, 7 do
        for k = 0, 119 do
          local len = lens[(k % 8) + 1]
          local base = "w" .. di .. "r" .. ri .. "k" .. k .. ":"
          local reps = math.ceil(len / #base) + 1
          local text = base:rep(reps):sub(1, len)
          local enc = codec.encodeForSend(text, { mode = "open", dialectId = di })
          local res = codec.processLine("Mowisz do Zedara: " .. enc.wire, { defaultDialectId = ri })
          h.eq(res.matched, true, "must match d=" .. di .. " r=" .. ri .. " k=" .. k)
          h.eq(res.content, text, "content d=" .. di .. " r=" .. ri .. " k=" .. k)
          checked = checked + 1
        end
      end
    end
    h.eq(checked, 7680)
  end },

  { name = "CRLF hardening: matchSpeakingLine and processLine handle raw telnet CR and LF endings", fn = function()
    local codec = makeCodec()
    local text = "linia z surowego telnetu crlf"
    local enc = codec.encodeForSend(text, { mode = "open", dialectId = 3 })
    local raw = "Arahi mowi do ciebie: " .. enc.wire
    for _, suffix in ipairs({ "\r", "\r\n" }) do
      local m = d.matchSpeakingLine(raw .. suffix)
      assert(m ~= nil, "match with suffix")
      h.eq(m.kto, "Arahi")
      h.eq(m.payload, enc.wire)
      local res = codec.processLine(raw .. suffix, {})
      h.eq(res.matched, true)
      h.eq(res.content, text)
      assert(not res.line:find("\r", 1, true), "no stray CR")
      h.eq(res.line, "Arahi mowi do ciebie: w ArkSylab dialekt krasnolud: " .. text)
    end
  end },
}
