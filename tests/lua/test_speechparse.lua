local sp = require('arksylab.speechparse')
local h = require('test_helpers')
local ark = require('arksylab.profile.arkadia').arkadiaProfile
local gd = require('arksylab.gen_data')

local function loadVectors()
  local p = (ARKSYLAB_TEST_ROOT or '.') .. '/tests/vectors/speech-vectors.json'
  local f = assert(io.open(p, 'rb'))
  local raw = f:read('*a')
  f:close()
  local json = require('json_helper')
  return assert(json.decode(raw))
end

local function tokens(s)
  local out = {}
  for w in s:gmatch('%S+') do out[#out + 1] = w end
  return out
end

return {
  { name = 'speechparse: all shared frame vectors match byte-for-byte', fn = function()
    local vs = loadVectors()
    assert(#vs.frames >= 60)
    for _, v in ipairs(vs.frames) do
      h.deepEq(sp.parseSpeechFrame(ark, v.argsText), v.expected, v.argsText)
    end
  end },

  { name = 'speechparse: matchAdverbPrefix edge contracts and binary search bounds', fn = function()
    h.deepEq(sp.matchAdverbPrefix(nil, nil), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix({}, { 'abc' }), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix({ adverbs = {}, adverbNoneToken = '.' }, { '.' }), { consumed = 1, phrase = '.' })
    h.deepEq(sp.matchAdverbPrefix({ adverbs = {} }, { '.' }), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix(ark, { 'zzz' }), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix({ adverbs = { 'quietly' }, adverbMinAbbrLength = 5 }, { 'quie', 'now' }), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix({ adverbs = { 'quietly' }, adverbMinAbbrLength = 5 }, { 'quiet', 'now' }), { consumed = 1, phrase = 'quiet' })
    h.deepEq(sp.matchAdverbPrefix({ adverbs = { 'quietly' }, adverbMinAbbrLength = 5 }, { 'quie' }), { consumed = 0, phrase = '' })
    h.deepEq(sp.matchAdverbPrefix(ark, { 'przez', 'ramie', 'x' }), { consumed = 2, phrase = 'przez ramie' })
    h.deepEq(sp.matchAdverbPrefix(ark, { '.' }), { consumed = 1, phrase = '.' })
    local noneDot = { adverbs = ark.adverbs, adverbMinAbbrLength = 3 }
    h.deepEq(sp.matchAdverbPrefix(noneDot, { '.' }), { consumed = 0, phrase = '' })
  end },

  { name = 'speechparse: exhaustive full vocabulary check across 1274 entries and generic branches', fn = function()
    local list = gd.profile.adverbs
    h.eq(#list, 1274)
    for _, entry in ipairs(list) do
      local m = sp.matchAdverbPrefix(ark, tokens(entry .. ' probka'))
      assert(m.consumed >= 1, 'entry must match: ' .. entry)
      h.eq(m.phrase, entry)
      assert(type(sp.parseSpeechFrame(ark, 'ppowiedz ' .. entry .. ' probka').adverb) == 'string')
    end
    local custom = {
      carrierCommands = { 'custom' }, sendPrefixes = { open = 'as', keyed = 'ash' },
      adverbs = { 'quietly' }, adverbMinAbbrLength = 3, adverbNoneToken = nil,
      adverbCarriers = { 'custom' }, adverbOptionalCarriers = {},
    }
    h.eq(sp.parseSpeechFrame(custom, 'custom quietly').mode, 'refuse')
    h.eq(sp.parseSpeechFrame(custom, 'custom quietly now').adverb, 'quietly')
    h.eq(sp.parseSpeechFrame(custom, 'custom plain text').text, 'plain text')
    h.eq(sp.parseSpeechFrame(custom, 'custom').mode, 'refuse')
    h.eq(sp.parseSpeechFrame(ark, 'unknownxyz abc').mode, 'unknown_carrier')
    h.eq(sp.parseSpeechFrame(ark, 'krzyknij').reason, 'no_content')
    h.eq(sp.parseSpeechFrame(ark, "'").reason, 'no_content')
    h.eq(sp.parseSpeechFrame(ark, 'szepnij').mode, 'target')
  end },
}
