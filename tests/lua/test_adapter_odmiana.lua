local o = require("arksylab.adapter.odmiana")
local h = require("test_helpers")

local NAMES = { 'Mianownik', 'Dopelniacz', 'Celownik', 'Biernik', 'Narzednik', 'Miejscownik' }

local function makeBlock(opts)
  opts = opts or {}
  local header = opts.header or 'Szary karczmarz'
  local mianownik = opts.mianownik or 'szary karczmarz'
  local keywords = opts.keywords or 'karczmarz, wlasciciel i stary znajomy'
  local withKeywords = opts.withKeywords
  if withKeywords == nil then withKeywords = true end
  local vals = { mianownik, 'szarego karczmarza', 'szaremu karczmarzowi', 'szarego karczmarza', 'szarym karczmarzem', 'szarym karczmarzu' }
  local lines = { header .. ' odmienia sie nastepujaco:', '' }
  for i, cn in ipairs(NAMES) do
    local val = (cn == 'Mianownik') and mianownik or vals[i]
    lines[#lines + 1] = cn .. ': ' .. val .. (i < 5 and ',' or '.')
  end
  lines[#lines + 1] = ''
  if withKeywords then lines[#lines + 1] = 'Rozpoznawane nazwy: ' .. keywords .. '.' end
  return lines
end

local function feedAll(reader, lines)
  for _, l in ipairs(lines) do
    local ret = reader.handleLine(l)
    assert(ret == nil, 'handleLine must never return a gag/eat directive')
  end
end

return {
  { name = "passive reader: 6 cases and keywords stored under phrase and keyword keys, zero sends and zero returns", fn = function()
    local cache = o.createOdmianaCache(100)
    local calls = {}
    local reader = o.createOdmianaReader({ cache = cache, sendQuiet = function(c) calls[#calls + 1] = c return true end })
    feedAll(reader, makeBlock())
    h.eq(#calls, 0)
    local e = reader.getOdmianaForms('Szary Karczmarz')
    assert(e ~= nil)
    h.eq(e.cases.Celownik, 'szaremu karczmarzowi')
    h.eq(e.cases.Dopelniacz, 'szarego karczmarza')
    h.deepEq(e.keywords, { 'karczmarz', 'wlasciciel', 'stary znajomy' })
    h.eq(reader.getOdmianaForms('wlasciciel').cases.Celownik, 'szaremu karczmarzowi')
    h.eq(reader.getOdmianaForms('stary znajomy').cases.Mianownik, 'szary karczmarz')
    h.eq(reader.enqueueDescriptions, nil)
  end },

  { name = "passive reader: partial blocks on bad order or foreign line never overwrite previous entries", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    feedAll(reader, makeBlock({ header = 'Staly wpis', mianownik = 'staly wpis' }))
    assert(reader.getOdmianaForms('staly wpis') ~= nil)
    feedAll(reader, {
      'Zly porzadek odmienia sie nastepujaco:',
      'Mianownik: zly porzadek,',
      'Celownik: zlemu porzadkowi,',
      'Dopelniacz: zlego porzadku,',
      'Biernik: zly porzadek,',
      'Narzednik: zlym porzadkiem,',
      'Miejscownik: zlym porzadku.',
    })
    h.eq(reader.getOdmianaForms('zly porzadek'), nil)
    reader.handleLine('Przeplatany opis odmienia sie nastepujaco:')
    reader.handleLine('Mianownik: przeplatany opis,')
    reader.handleLine('Ktos wszedl do pokoju i cos powiedzial')
    local blk = makeBlock()
    for i = 4, #blk do reader.handleLine(blk[i]) end
    h.eq(reader.getOdmianaForms('przeplatany opis'), nil)
    assert(reader.getOdmianaForms('staly wpis') ~= nil)
  end },

  { name = "passive reader: case block without keywords saved on 6th case, late keywords line not attached", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    feedAll(reader, makeBlock({ withKeywords = false }))
    assert(reader.getOdmianaForms('szary karczmarz') ~= nil)
    h.eq(#reader.getOdmianaForms('szary karczmarz').keywords, 0)
    reader.handleLine('Ktos cos powiedzial po tabeli')
    reader.handleLine('Rozpoznawane nazwy: pozny klucz.')
    h.eq(reader.getOdmianaForms('pozny klucz'), nil)
  end },

  { name = "passive reader: resetForCharacterSwitch and destroy clear cache and are idempotent", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    feedAll(reader, makeBlock())
    assert(cache.size > 0)
    reader.resetForCharacterSwitch()
    h.eq(cache.size, 0)
    reader.destroy()
    reader.destroy()
    feedAll(reader, makeBlock())
    h.eq(cache.size, 0)
    h.eq(reader.getOdmianaForms('szary karczmarz'), nil)
  end },

  { name = "helper contracts: normalizeOdmianaKey, LRU capacity, has vs get recency and trigger matcher", fn = function()
    h.eq(o.normalizeOdmianaKey('  Alabaster  '), 'alabaster')
    local c = o.createOdmianaCache(2)
    c.set('a', { v = 1 }); c.set('b', { v = 2 }); c.set('c', { v = 3 })
    h.eq(c.size, 2)
    h.eq(c.has('a'), false)
    h.eq(c.has('c'), true)
    -- LRU recency via get: 'b' is oldest, reading it protects it from eviction by 'd'
    c.get('b')
    c.set('d', { v = 4 })
    h.eq(c.has('b'), true)
    h.eq(c.has('c'), false)
    assert(o.odmienTriggerMatches('X odmienia sie nastepujaco:'))
    assert(o.odmienTriggerMatches('Celownik: x,'))
    assert(o.odmienTriggerMatches('Rozpoznawane nazwy: a.'))
    assert(o.odmienTriggerMatches('X odmieniaja sie nastepujaco:'))
    assert(not o.odmienTriggerMatches('Zwykla linia mowy o odmienie'))
  end },

  { name = "server format with blank and whitespace-only lines inside block keeps collecting", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    local header = 'Karczmarz stary odmienia sie nastepujaco:'
    reader.handleLine(header)
    assert(reader.handleLine('   ') == nil)
    reader.handleLine('')
    feedAll(reader, {
      'Mianownik: karczmarz stary,',
      'Dopelniacz: karczmarza starego,',
      'Celownik: karczmarzowi staremu,',
      'Biernik: karczmarza starego,',
      'Narzednik: karczmarzem starym,',
      'Miejscownik: karczmarzu starym.',
    })
    reader.handleLine('')
    reader.handleLine('Rozpoznawane nazwy: karczmarz, barman i miejscowy.')
    local forms = reader.getOdmianaForms('karczmarz stary')
    assert(forms ~= nil)
    h.eq(forms.cases.Celownik, 'karczmarzowi staremu')
    h.eq(forms.cases.Miejscownik, 'karczmarzu starym')
    h.eq(#forms.keywords, 3)
    assert(reader.getOdmianaForms('miejscowy') ~= nil)
  end },

  { name = "foreign non-empty line between cases drops block without gagging it; next clean block works", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    reader.handleLine('Karczmarz stary odmienia sie nastepujaco:')
    reader.handleLine('Mianownik: karczmarz stary,')
    assert(reader.handleLine('Ktos inny powiedzial cos obcego') == nil)
    reader.handleLine('Dopelniacz: karczmarza starego,')
    reader.handleLine('Celownik: karczmarzowi staremu,')
    reader.handleLine('Biernik: karczmarza starego,')
    reader.handleLine('Narzednik: karczmarzem starym,')
    reader.handleLine('Miejscownik: karczmarzu starym.')
    h.eq(reader.getOdmianaForms('karczmarz stary'), nil)
    feedAll(reader, makeBlock({ header = 'Karczmarz stary', mianownik = 'karczmarz stary', keywords = 'karczmarz, barman', withKeywords = true }))
    assert(reader.getOdmianaForms('karczmarz stary') ~= nil)
  end },

  { name = "cases without preceding header never create entries; case regex needs trailing comma or dot", fn = function()
    local cache = o.createOdmianaCache(100)
    local reader = o.createOdmianaReader({ cache = cache })
    for _, cn in ipairs(NAMES) do reader.handleLine(cn .. ': cos tam,') end
    h.eq(reader.getOdmianaForms('cos tam'), nil)
    h.eq(cache.size, 0)
    reader.handleLine('Test odmienia sie nastepujaco:')
    reader.handleLine('Mianownik: brak kropki lub przecinka')
    reader.handleLine('Dopelniacz: x,')
    h.eq(cache.size, 0)
  end },
}
