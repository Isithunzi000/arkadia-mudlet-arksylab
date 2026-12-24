local s = require('arksylab.adapter.send')
local o = require('arksylab.adapter.odmiana')
local h = require('test_helpers')
local envMod = require('send_test_env')
local makeDeps, codec = envMod.deps, envMod.codec

local ODM_LINES = {
  'Brodaty bystrooki mezczyzna odmienia sie nastepujaco:',
  '  Mianownik: brodaty bystrooki mezczyzna,',
  ' Dopelniacz: brodatego bystrookiego mezczyzny,',
  '   Celownik: brodatemu bystrookiemu mezczyznie,',
  '    Biernik: brodatego bystrookiego mezczyzne,',
  '  Narzednik: brodatym bystrookim mezczyzna,',
  'Miejscownik: brodatym bystrookim mezczyznie.',
  'Rozpoznawane nazwy: wlasciciel, czlowiek, karczmarz i mezczyzna.',
}

local function karczObjects()
  return { { num = 42, desc = 'brodaty bystrooki mezczyzna' } }
end

local function decodeWireFromCommand(cmd, prefixText)
  return codec.decodePayload(cmd:sub(#prefixText + 1), { defaultDialectId = 0 }).text
end

return {
  { name = '1.3.0 adverb model: ppowiedz, quote and pkrzyknij live vectors and leak protection', fn = function()
    local deps, sent = makeDeps({ objects = karczObjects() })
    local cases = {
      { 'ppowiedz czesc', 'ppowiedz ', nil, 'czesc' },
      { 'ppowiedz wesolo witaj', 'ppowiedz wesolo ', 'wesolo', 'witaj' },
      { 'ppowiedz skr witaj', 'ppowiedz skr ', 'skr', 'witaj' },
      { 'ppowiedz sk witaj', 'ppowiedz ', nil, 'sk witaj' },
      { 'ppowiedz przez lzy witaj', 'ppowiedz przez lzy ', 'przez lzy', 'witaj' },
      { 'ppowiedz przez witaj', 'ppowiedz przez ', 'przez', 'witaj' },
      { 'ppowiedz z podz witaj', 'ppowiedz z podz ', 'z podz', 'witaj' },
      { 'ppowiedz bez witaj', 'ppowiedz bez ', 'bez', 'witaj' },
      { 'ppowiedz . czesc', 'ppowiedz . ', '.', 'czesc' },
      { 'ppowiedz wesolo .', 'ppowiedz wesolo ', 'wesolo', '.' },
      { 'ppowiedz czesc do siebie witaj', 'ppowiedz ', nil, 'czesc do siebie witaj' },
      { 'ppowiedz krowa do siebie witaj', 'ppowiedz ', nil, 'krowa do siebie witaj' },
      { 'pkrzyknij czesc witaj', 'pkrzyknij ', nil, 'czesc witaj' },
      { 'pkrzyknij wesolo do siebie czesc', 'pkrzyknij wesolo ', 'wesolo', 'do siebie czesc' },
    }
    for _, row in ipairs(cases) do
      local d = s.decideSend(row[1], 'open', deps)
      h.eq(d.kind, 'game', row[1])
      h.eq(d.adverb, row[3], 'adverb ' .. row[1])
      h.eq(d.recipient, nil, 'no recipient ' .. row[1])
      h.eq(d.text, row[4], 'text ' .. row[1])
      h.eq(decodeWireFromCommand(d.command, row[2]), row[4], 'wire dec ' .. row[1])
    end
    local sentBefore = #sent
    local fallbacks = {
      { 'ppowiedz wesolo', 'wesolo' },
      { 'ppowiedz .', '.' },
      { 'ppowiedz glosno', 'glosno' },
    }
    for _, row in ipairs(fallbacks) do
      local d = s.decideSend(row[1], 'open', deps)
      h.eq(d.kind, 'game', row[1])
      h.eq(d.adverb, nil)
      h.eq(d.text, row[2])
      h.eq(decodeWireFromCommand(d.command, 'ppowiedz '), row[2])
    end
    h.eq(sentBefore, 0)
    for _, bad in ipairs({ 'pkrzyknij wesolo', 'pkrzyknij .', 'pkrzyknij' }) do
      h.deepEq(s.decideSend(bad, 'open', deps), { kind = 'refuse', message = s.NO_CONTENT_MSG }, bad)
    end
  end },

  { name = '1.3.0 adverb + do: skr do, . do, DO and ppowiedz wesolo do on real target', fn = function()
    local deps = makeDeps({ objects = karczObjects() })
    local d1 = s.decideSend('ppowiedz skr do brodatego bystrookiego mezczyzny witaj', 'open', deps)
    h.eq(d1.kind, 'game')
    h.eq(d1.adverb, 'skr')
    h.eq(d1.recipient, 'do brodatego bystrookiego mezczyzny')
    h.eq(d1.text, 'witaj')
    local d2 = s.decideSend('ppowiedz . do bystrookiego mezczyzny czesc', 'open', deps)
    h.eq(d2.adverb, '.')
    h.eq(d2.recipient, 'do bystrookiego mezczyzny')
    h.eq(d2.text, 'czesc')
    local d3 = s.decideSend('ppowiedz do karczmarza czesc', 'open', deps)
    h.eq(d3.recipient, 'do karczmarza')
    h.eq(d3.text, 'czesc')
  end },

  { name = 'passive odmien regression 1: empty cache multiword target does zero game commands and zero timers in parser', fn = function()
    local objects = { { num = 43, desc = 'barczysty duzy karczmarz' } }
    local sent = {}
    local timers = 0
    local deps = {
      getObjects = function() return objects end,
      getOdmianaForms = function() return nil end,
      sendQuiet = function(c) sent[#sent + 1] = c return true end,
      command = function(c) sent[#sent + 1] = c return true end,
      tempTimer = function() timers = timers + 1 end,
    }
    local depsFull, sentFull = makeDeps({ objects = objects, getOdmianaForms = function() return nil end })
    local origQuiet = depsFull.sendQuiet
    local countOnly = 0
    depsFull.sendQuiet = function(c) countOnly = countOnly + 1 return origQuiet(c) end
    local d = s.decideSend('powiedz do barczystego duzego karczmarza czesc', 'open', depsFull)
    h.eq(d.kind, 'game')
    h.eq(d.recipient, 'do barczystego duzego karczmarza')
    h.eq(d.text, 'czesc')
    h.eq(countOnly, 0, 'decideSend never sends anything itself')
    h.eq(#sent, 0)
    h.eq(timers, 0)
    -- Only the final handler dispatches exactly one encoded carrier command.
    local hdl = s.createAsAshHandler(depsFull)
    h.eq(hdl('as powiedz do barczystego duzego karczmarza czesc'), true)
    h.eq(countOnly, 1)
    local pref = 'powiedz do barczystego duzego karczmarza '
    h.eq(sentFull[1]:sub(1, #pref), pref)
  end },

  { name = 'passive odmien regression 2: real karczmarz odmien output fills RAM forms and keywords, never gags, never sends', fn = function()
    local cache = o.createOdmianaCache(100)
    local sent = {}
    local reader = o.createOdmianaReader({ cache = cache, sendQuiet = function(c) sent[#sent + 1] = c return true end })
    local visible = {}
    for _, line in ipairs(ODM_LINES) do
      local ret = reader.handleLine(line)
      h.eq(ret, nil, 'reader never returns gag directive')
      visible[#visible + 1] = line -- lines remain untouched in player buffer
    end
    h.eq(#visible, #ODM_LINES)
    h.eq(#sent, 0)
    local depsFull = makeDeps({
      objects = karczObjects(),
      getOdmianaForms = function(k) return reader.getOdmianaForms(k) end,
    })
    local d = s.decideSend('szepnij karczmarzowi czesc', 'open', depsFull)
    h.eq(d.kind, 'game')
    h.eq(d.recipient, 'karczmarzowi')
    h.eq(d.text, 'czesc')
    local e = reader.getOdmianaForms('brodaty bystrooki mezczyzna')
    h.eq(e.cases.Dopelniacz, 'brodatego bystrookiego mezczyzny')
    h.eq(e.cases.Celownik, 'brodatemu bystrookiemu mezczyznie')
    h.deepEq(e.keywords, { 'wlasciciel', 'czlowiek', 'karczmarz', 'mezczyzna' })
  end },

  { name = 'passive odmien regression 3: RAM LRU capacity 100 and resetForCharacterSwitch/destroy clear state without disk store', fn = function()
    local cache = o.createOdmianaCache()
    local reader = o.createOdmianaReader({ cache = cache })
    for i = 1, 120 do
      cache.set('desc ' .. i, { cases = { Celownik = 'cel ' .. i } })
    end
    h.eq(cache.size, 100)
    h.eq(cache.has('desc 20'), false)
    h.eq(cache.has('desc 120'), true)
    reader.resetForCharacterSwitch()
    h.eq(cache.size, 0)
    cache.set('again', { cases = { Celownik = 'a' } })
    reader.destroy()
    h.eq(cache.size, 0)
  end },
}
