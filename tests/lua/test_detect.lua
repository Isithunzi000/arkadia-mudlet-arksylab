local d = require("arksylab.detect")
local s = require("arksylab.syllables")
local idx = require("arksylab.index")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local function makeTables() return s.loadDefaultDialects() end

return {
  { name = "normalizePayload: lowercase, strips trailing non [a-z ] chars, idempotent", fn = function()
    h.eq(d.normalizePayload("Bababa Baba."), "bababa baba")
    h.eq(d.normalizePayload("Bababa Baba"), "bababa baba")
    h.eq(d.normalizePayload("bababa baba..."), "bababa baba")
    h.eq(d.normalizePayload("bababa baba!"), "bababa baba")
    h.eq(d.normalizePayload(d.normalizePayload("Bababa Baba.")), "bababa baba")
    h.eq(d.normalizePayload("ba-baba baba"), "ba-baba baba")
  end },

  { name = "matchSpeakingLine: foreign line shapes", fn = function()
    local m1 = d.matchSpeakingLine("Jakis mezczyzna krzyczy na barce: bubabaka bubabaka")
    assert(m1 ~= nil)
    h.eq(m1.kto, "Jakis mezczyzna")
    h.eq(m1.verb, "krzyczy")
    h.eq(m1.mid, " na barce")
    h.eq(m1.payload, "bubabaka bubabaka")
    local m2 = d.matchSpeakingLine("Straznik szepcze do ciebie: Nie tu!")
    h.eq(m2.verb, "szepcze")
    h.eq(m2.payload, "Nie tu!")
    local m3 = d.matchSpeakingLine("Kapitan krzyczy : Zywiej machac wioslami!")
    h.eq(m3.verb, "krzyczy")
    h.eq(m3.payload, "Zywiej machac wioslami!")
    local m4 = d.matchSpeakingLine("Glos polelfki mowi z nilfgaardzkim akcentem: cos")
    h.eq(m4.verb, "mowi")
    h.eq(m4.mid, " z nilfgaardzkim akcentem")
  end },

  { name = "matchSpeakingLine: own echoes", fn = function()
    local e1 = d.matchSpeakingLine("Mowisz: bubabaka")
    assert(e1 ~= nil)
    h.eq(e1.verb, "mowisz")
    h.eq(e1.payload, "bubabaka")
    local e2 = d.matchSpeakingLine("Szepczesz do alabaster: bubabaka")
    h.eq(e2.verb, "szepczesz")
    h.eq(e2.mid, " do alabaster")
    local e3 = d.matchSpeakingLine("Krzyczysz: hej")
    h.eq(e3.verb, "krzyczysz")
  end },

  { name = "matchSpeakingLine rejects non-speaking lines", fn = function()
    h.eq(d.matchSpeakingLine("Nie tu!"), nil)
    h.eq(d.matchSpeakingLine("On macha reka: cos"), nil)
    h.eq(d.matchSpeakingLine("X mowi:"), nil)
    local m = d.matchSpeakingLine("X mowi: za krotko")
    assert(m ~= nil)
    h.eq(m.payload, "za krotko")
  end },

  { name = "candidateScore: fraction of payload tokens in the union", fn = function()
    local tables = makeTables()
    local human = tables.byKey["human"]
    local wire = human.syllables[1]:rep(4) .. " " .. human.syllables[1]:rep(2)
    h.eq(d.candidateScore(wire, tables.union), 1)
    h.eq(d.candidateScore("bubabaka nie qqqx", tables.union), 4 / 6)
    h.eq(d.candidateScore("Nie tu!", tables.union), 0)
    assert(d.candidateScore("ba ba ba xx", tables.union) < 0.8)
  end },

  { name = "extractFrameCandidates: split-point scan from the payload start", fn = function()
    local tables = makeTables()
    local human = tables.byKey["human"]
    local frameTokens = human.syllables[1]:rep(4)
    local withPrefix = "do alabaster " .. frameTokens
    local cands = d.extractFrameCandidates(withPrefix, tables)
    local ok = {}
    for _, c in ipairs(cands) do if c.frameText == frameTokens then ok[#ok + 1] = c end end
    h.eq(#ok, 1)
    h.eq(ok[1].skipTokens, 2)
  end },

  { name = "extractFrameCandidates: pure payload, no prefix", fn = function()
    local tables = makeTables()
    local elf = tables.byKey["elf"]
    local frameText = elf.syllables[2]:rep(4)
    local cands = d.extractFrameCandidates(frameText, tables)
    h.eq(#cands, 1)
    h.eq(cands[1].skipTokens, 0)
    h.eq(cands[1].frameText, frameText)
  end },

  { name = "extractFrameCandidates: nothing to find", fn = function()
    local tables = makeTables()
    h.eq(#d.extractFrameCandidates("Nie tu!", tables), 0)
    h.eq(#d.extractFrameCandidates("", tables), 0)
  end },

  { name = "long subject descriptions (61-120 chars, parenthetical traits) are matched and decoded", fn = function()
    local subject = "Stojacy wysoki czlowiek " .. ("(w bardzo szerokim kapeluszu) "):rep(2):gsub("%s+$", "")
    assert(#subject > 60 and #subject <= 120, "subject length " .. #subject)
    local codec = idx.createCodec({ tables = makeTables(), profile = ark })
    local key = h.deriveKeyNative("long-subject-pass")
    local enc = codec.encodeForSend("Dziala odbior sylab.", { mode = "keyed", dialectId = 1, key = key, rng = h.rngSeq(101) })
    local res = codec.processLine(subject .. " mowi: " .. enc.wire, { key = key })
    h.eq(res.matched, true)
    h.eq(res.content, "Dziala odbior sylab.")
  end },

  { name = "long middle segments (41-200 chars) are matched and decoded", fn = function()
    local codec = idx.createCodec({ tables = makeTables(), profile = ark })
    local enc = codec.encodeForSend("Wiadomosc w jezyku.", { mode = "open", dialectId = 0 })
    local langMid = " po tileansku, ale udaje ci sie zrozumiec tylko czesc"
    assert(#langMid > 40 and #langMid <= 200)
    local r1 = codec.processLine("Ktos mowi" .. langMid .. ": " .. enc.wire)
    h.eq(r1.matched, true)
    h.eq(r1.content, "Wiadomosc w jezyku.")
    local longRecipientMid = " do Alabaster w towarzystwie bardzo dlugiej liczby towarzyszy"
    assert(#longRecipientMid > 40 and #longRecipientMid <= 200)
    local m = d.matchSpeakingLine("Mowisz" .. longRecipientMid .. ": " .. enc.wire)
    assert(m ~= nil)
    local r2 = codec.processLine("Mowisz" .. longRecipientMid .. ": " .. enc.wire)
    h.eq(r2.matched, true)
    h.eq(r2.content, "Wiadomosc w jezyku.")
  end },

  { name = "verb requires a word boundary after it (mowiac is not mowi)", fn = function()
    h.eq(d.matchSpeakingLine("Ktos mowiac: ab ab ab ab"), nil)
    assert(d.matchSpeakingLine("Mowisz: czesc") ~= nil)
    assert(d.matchSpeakingLine("Mowisz: ab ab ab ab") ~= nil)
  end },

  { name = "subject and middle caps bound the pattern at 120 and 200 chars", fn = function()
    h.eq(d.matchSpeakingLine(("A"):rep(125) .. " mowi: ab ab ab"), nil)
    h.eq(d.matchSpeakingLine("Mowi" .. (" x"):rep(105) .. ": ab ab ab"), nil)
  end },
}
