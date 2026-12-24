local tp = require('arksylab.targetparse')
local h = require('test_helpers')

local function loadVectors()
  local p = (ARKSYLAB_TEST_ROOT or '.') .. '/tests/vectors/speech-vectors.json'
  local f = assert(io.open(p, 'rb'))
  local raw = f:read('*a')
  f:close()
  local json = require('json_helper')
  return assert(json.decode(raw))
end

return {
  { name = 'targetparse: all shared target vectors match layers A/B/C', fn = function()
    local vs = loadVectors()
    assert(#vs.targets >= 25)
    for _, v in ipairs(vs.targets) do
      local deps = {
        getObjects = function() return v.objects end,
        getOdmianaForms = function(k) return v.odmiana[k] end,
      }
      local got = tp.pickTarget(v.text, v.preferCase, v.allowSingleWordFallback, deps, { allowShortcuts = v.allowShortcuts })
      h.deepEq(got, v.expected, v.name)
    end
  end },

  { name = 'targetparse: wordsMatch strict, adjective relaxed and UTF-16 code units parity', fn = function()
    h.eq(tp.wordsMatch('duzy', 'duzego'), false)
    h.eq(tp.adjectiveWordsMatch('duzego', 'duzy'), true)
    h.eq(tp.adjectiveWordsMatch('duzego', 'duzzzowo'), false)
    h.eq(tp.wordsMatch('', 'abc'), false)
    h.eq(tp.wordsMatch('abc', ''), false)
    h.eq(tp.wordsMatch('Ala', 'ala'), true)
    h.eq(tp.wordsMatch('mezczyzny', 'mezczyzna'), true)
    h.eq(tp.wordsMatch('abcdx', 'abcdef'), true)
    h.eq(tp.wordsMatch('abx', 'abcdefgh'), false)
    h.eq(tp.wordsMatch('cz', 'czlowiek'), false)
    local capL = string.char(0xC5, 0x81) -- UTF-8 L with stroke uppercase
    local lowL = string.char(0xC5, 0x82)
    local smile = string.char(0xF0, 0x9F, 0x98, 0x80)
    local euro = string.char(0xE2, 0x82, 0xAC)
    assert(tp.wordsMatch('ab' .. euro, 'ab' .. euro) == true)
    assert(tp.wordsMatch(smile .. 'abc', smile .. 'abd') == true)
    assert(tp.wordsMatch(smile .. 'ab', smile .. 'ax') == false)
    assert(tp.wordsMatch(smile .. 'abcd', smile .. 'abcX') == true)
  end },

  { name = 'targetparse: defensive data branches, callbacks errors, pool and shortcut options', fn = function()
    h.deepEq(tp.buildPhrasePool(nil, 'Dopelniacz'), {})
    h.deepEq(tp.buildPhrasePool({ getObjects = 'no' }, 'Dopelniacz'), {})
    h.deepEq(tp.buildPhrasePool({ getObjects = function() error('boom') end }, 'Dopelniacz'), {})
    h.deepEq(tp.buildPhrasePool({ getObjects = function() return 5 end }, 'Dopelniacz'), {})
    h.deepEq(tp.buildPhrasePool({ getObjects = function() return { 5, { avatar = true, desc = 'X' }, { desc = '  ' }, { desc = 42 } } end }, 'Dopelniacz'), {})
    local formsCases = {
      getObjects = function() return { { desc = 'stary karczmarz' } } end,
      getOdmianaForms = function() return { cases = { Dopelniacz = 'starego karczmarza', Celownik = '' }, keywords = { 'szef', 12 } } end,
    }
    local pool = tp.buildPhrasePool(formsCases, 'Dopelniacz')
    assert(#pool >= 3)
    local formsNoCases = {
      getObjects = function() return { { desc = 'stary karczmarz' } } end,
      getOdmianaForms = 'no',
    }
    h.eq(#tp.buildPhrasePool(formsNoCases, 'Dopelniacz'), 1)
    local formsNonTable = {
      getObjects = function() return { { desc = 'stary karczmarz' } } end,
      getOdmianaForms = function() return 9 end,
    }
    h.eq(#tp.buildPhrasePool(formsNonTable, 'Dopelniacz'), 1)
    local formsNoKw = {
      getObjects = function() return { { desc = 'stary karczmarz' } } end,
      getOdmianaForms = function() return { cases = { Dopelniacz = 'starego karczmarza' }, keywords = 'no' } end,
    }
    h.eq(#tp.buildPhrasePool(formsNoKw, 'Dopelniacz'), 2)
    local formsPrefMerge = {
      getObjects = function() return { { desc = 'a b' }, { desc = 'a b' } } end,
      getOdmianaForms = function() return { cases = { Celownik = 'x y' }, keywords = { 'x y' } } end,
    }
    local merged = tp.buildPhrasePool(formsPrefMerge, 'Celownik')
    h.eq(#merged, 2)
h.eq(merged[2].prefer, true)
    local preferMerged = tp.buildPhrasePool({
      getObjects = function() return { { desc = 'x y' }, { desc = 'z' } } end,
      getOdmianaForms = function() return { cases = { Dopelniacz = 'x y' } } end,
    }, 'Celownik')
    assert(#preferMerged >= 2)

    local depsNilOdm = { getObjects = function() return { { num = 3, desc = 'stary karczmarz' } } end }
    h.deepEq(tp.pickTarget('starego karczmarza czesc', 'Dopelniacz', true, depsNilOdm), { target = 'starego karczmarza', content = 'czesc' })
    local objNoNum = { getObjects = function() return { { desc = 'inny opis', shortcut = 'bob' } } end }
    h.deepEq(tp.pickTarget('@bob czesc', 'Dopelniacz', true, objNoNum, { allowShortcuts = true }), { target = '@bob', content = 'czesc' })
    local objShortOneChar = { getObjects = function() return { { num = 4, desc = 'inny opis', shortcut = 'b' } } end }
    h.deepEq(tp.pickTarget('@ czesc', 'Dopelniacz', true, objShortOneChar, { allowShortcuts = true }), { target = '@', content = 'czesc' })
    h.deepEq(tp.pickTarget('@b czesc', 'Dopelniacz', true, objShortOneChar, { allowShortcuts = true }), { target = 'ob_4', content = 'czesc' })
    h.deepEq(tp.pickTarget('stary', 'Dopelniacz', false, depsNilOdm), { error = 'missing' })
    h.eq(tp.wordsMatch(nil, 'abc'), false)
    h.eq(tp.adjectiveWordsMatch(nil, nil), false)
  end },
}
