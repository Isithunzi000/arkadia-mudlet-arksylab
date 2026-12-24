local s = require("arksylab.adapter.send")
local m = require("arksylab.messages")
local h = require("test_helpers")
local envMod = require("send_test_env")
local makeDeps, codec = envMod.deps, envMod.codec

local function decodeTail(fullCommand, prefixText, opts)
  assert(fullCommand:sub(1, #prefixText) == prefixText, 'command should start with ' .. prefixText .. ' got ' .. fullCommand:sub(1, 80))
  local wire = fullCommand:sub(#prefixText + 1)
  local o = { defaultDialectId = 0, key = nil }
  if opts then for k, v in pairs(opts) do o[k] = v end end
  return { wire = wire, dec = codec.decodePayload(wire, o) }
end

return {
  { name = "handler eats only whole as/ash token returning true, others false without sending", fn = function()
    local deps, sent = makeDeps()
    local handler = s.createAsAshHandler(deps)
    for _, c in ipairs({ 'powiedz hej', 'asymetria cos', 'asy test', 'ashley cos', '/arksylab status', 'opcje szerokosc 0' }) do
      h.eq(handler(c), false, c)
    end
    h.eq(#sent, 0)
    h.eq(handler('as powiedz probka'), true)
    h.eq(#sent, 1)
    h.eq(handler('ash powiedz probka kluczowa'), true)
    h.eq(#sent, 2)
    h.eq(handler('  AS POWIEDZ duze litery '), true)
    h.eq(#sent, 3)
  end },

  { name = "open powiedz preserves diacritics in content and sends clean wire via sendQuiet", fn = function()
    local deps, sent, printed = makeDeps()
    local handler = s.createAsAshHandler(deps)
    local text = string.char(0xC5, 0xBC, 0xC3, 0xB3, 0xC5, 0x82, 0xC4, 0x87) .. ' test 123'
    h.eq(handler('as powiedz ' .. text), true)
    h.eq(#sent, 1)
    h.eq(sent[1]:sub(1, 8), 'powiedz ')
    assert(not sent[1]:lower():sub(1, 3):match('^as '))
    local wire = sent[1]:sub(9)
    assert(wire:match('^[a-z ]+$'))
    h.eq(codec.decodePayload(wire, { defaultDialectId = 0 }).text, text)
    h.eq(#printed, 0)
  end },

  { name = "szepnij: single-word dative, RAM pool, ob_ and NO @ shortcut expansion or shortcut reads", fn = function()
    local objects = {
      { num = 101, desc = 'szary dziarski czlowiek' },
      { num = 102, desc = 'mlody wysoki elf' },
      { num = 103, desc = 'gracz testowy', avatar = true },
    }
    -- Guard shortcut field via proxy-like metatable __index
    local baseObj = objects[1]
    local guarded = setmetatable({}, { __index = function(_, k) if k == 'shortcut' then error('shortcut must not be read') end return baseObj[k] end })
    objects[1] = guarded
    local deps, sent = makeDeps({ objects = objects })
    local handler = s.createAsAshHandler(deps)
    handler('as szepnij karczmarzowi probka pierwsza')
    handler('as szepnij andrzejowi probka druga')
    handler('as szepnij szaremu dziarskiemu czlowiekowi trzecia proba')
    handler('as szepnij ob_102 piata proba')
    handler('as szepnij @1 czwarta proba')
    h.eq(#sent, 5)
    h.eq(decodeTail(sent[1], 'szepnij karczmarzowi ').dec.text, 'probka pierwsza')
    h.eq(decodeTail(sent[2], 'szepnij andrzejowi ').dec.text, 'probka druga')
    h.eq(decodeTail(sent[3], 'szepnij szaremu dziarskiemu czlowiekowi ').dec.text, 'trzecia proba')
    h.eq(decodeTail(sent[4], 'szepnij ob_102 ').dec.text, 'piata proba')
    h.eq(sent[5]:sub(1, #'szepnij @1 '), 'szepnij @1 ')
    h.eq(decodeTail(sent[5], 'szepnij @1 ').dec.text, 'czwarta proba')
    local dAt = s.decideSend('powiedz do @tank tresc', 'open', deps)
    h.eq(dAt.kind, 'game')
    h.eq(dAt.recipient, 'do @tank')
  end },

  { name = "refusals: missing recipient content (pool, ob_ or single token) send nothing and print ASCII refusal", fn = function()
    local deps, sent, printed = makeDeps()
    local handler = s.createAsAshHandler(deps)
    local cases = {
      'as powiedz do szarego dziarskiego czlowieka', 'as powiedz do karczmarz', "as ' do karczmarz",
      'as szepnij wlasciciel', 'as szepnij szaremu dziarskiemu czlowiekowi', 'as ppowiedz do karczmarz',
      'as ppowiedz wesolo do karczmarz', 'as " do karczmarz', 'as "wesolo do karczmarza',
      'ash powiedz do karczmarz', 'ash szepnij wlasciciel', 'ash ppowiedz wesolo do szarego dziarskiego czlowieka',
      'as powiedz do ob_101', 'as szepnij ob_102', 'as powiedz do nieznany-wyraz', 'ash powiedz do nieznany-inny',
      'as powiedz do', 'ash ppowiedz do', 'as szepnij',
    }
    for _, c in ipairs(cases) do h.eq(handler(c), true, c) end
    h.eq(#sent, 0)
    h.eq(#printed, #cases)
    for _, p in ipairs(printed) do
      h.eq(p, s.TARGET_REFUSAL_MSG)
      h.assertAsciiText(p, 'refusal')
    end
  end },

  { name = "powiedz do, powiedz without do, krzyknij and apostrophe formats", fn = function()
    local deps, sent = makeDeps()
    local handler = s.createAsAshHandler(deps)
    handler('as powiedz do szarego dziarskiego czlowieka tresc powiedzenia')
    handler('as powiedz hej wszystkim')
    handler('as krzyknij uwaga na polnoc')
    handler("as 'sklejony apostrof dziala")
    handler("as ' z odstepem")
    h.eq(#sent, 5)
    h.eq(decodeTail(sent[1], 'powiedz do szarego dziarskiego czlowieka ').dec.text, 'tresc powiedzenia')
    h.eq(decodeTail(sent[2], 'powiedz ').dec.text, 'hej wszystkim')
    h.eq(decodeTail(sent[3], 'krzyknij ').dec.text, 'uwaga na polnoc')
    h.eq(decodeTail(sent[4], "' ").dec.text, 'sklejony apostrof dziala')
    h.eq(decodeTail(sent[5], "' ").dec.text, 'z odstepem')
  end },

  { name = "ppowiedz and quote adverb only before do or plain speech; pkrzyknij adverb", fn = function()
    local deps, sent, printed = makeDeps()
    local handler = s.createAsAshHandler(deps)
    handler('as ppowiedz wesolo do karczmarza czesc z przyslowkiem')
    handler('as ppowiedz do karczmarza bez przyslowka')
    handler('as "wesolo do karczmarza przez cudzyslow')
    handler('as ppowiedz wesolo proba bez do')
    handler('as ppowiedz spokojnie radosnie do karczmarza zly przyslowek')
    handler('as pkrzyknij wesolo proba jeden')
    h.eq(#sent, 6)
    h.eq(decodeTail(sent[1], 'ppowiedz wesolo do karczmarza ').dec.text, 'czesc z przyslowkiem')
    h.eq(decodeTail(sent[2], 'ppowiedz do karczmarza ').dec.text, 'bez przyslowka')
    h.eq(decodeTail(sent[3], '" wesolo do karczmarza ').dec.text, 'przez cudzyslow')
    h.eq(decodeTail(sent[4], 'ppowiedz wesolo ').dec.text, 'proba bez do')
    h.eq(decodeTail(sent[5], 'ppowiedz spokojnie ').dec.text, 'radosnie do karczmarza zly przyslowek')
    h.eq(decodeTail(sent[6], 'pkrzyknij wesolo ').dec.text, 'proba jeden')
    h.eq(#printed, 0)
    h.eq(handler('as pkrzyknij wesolo'), true)
    h.eq(handler('as pkrzyknij'), true)
    h.eq(#sent, 6)
  end },

  { name = "byte limits and missing passphrase refuse with catalog ASCII texts before fetching key", fn = function()
    local deps, sent, printed, keyCalls = makeDeps()
    local handler = s.createAsAshHandler(deps)
    handler('as powiedz ' .. ('a'):rep(1241))
    h.eq(#sent, 1)
    handler('as powiedz ' .. ('a'):rep(1242))
    h.eq(#sent, 1)
    h.eq(printed[1], m.translate('error.overLimit', { mode = 'jawny', max = 1241, actual = 1242 }, 'pl'))
    handler('ash powiedz ' .. ('a'):rep(1215))
    h.eq(#sent, 1)
    h.eq(printed[2], m.translate('error.overLimit', { mode = 'haslowy', max = 1214, actual = 1215 }, 'pl'))
    h.eq(keyCalls(), 0)

    local nd, ns, np, nk = makeDeps({ hasPassphrase = function() return false end })
    h.eq(s.createAsAshHandler(nd)('ash szepnij karczmarzowi tajne'), true)
    h.eq(#ns, 0)
    h.eq(np[1], m.translate('error.keyedNeedsPassphrase', {}, 'pl'))
    h.eq(nk(), 0)
    h.assertAsciiText(np[1])
  end },

  { name = "keyed ash roundtrip with key and chosen dialect, unknown carrier and separators in body", fn = function()
    local key = string.rep(string.char(42), 32)
    local deps, sent, printed = makeDeps({ getDialectId = function() return 3 end, key = key })
    local handler = s.createAsAshHandler(deps)
    local secret = 'sekretna wiadomosc ' .. string.char(0xC4, 0x85, 0xC4, 0x99)
    handler('ash szepnij karczmarzowi ' .. secret)
    h.eq(#sent, 1)
    local wire = sent[1]:sub(#'szepnij karczmarzowi ' + 1)
    local dec = codec.decodePayload(wire, { key = key, defaultDialectId = 3 })
    h.eq(dec.text, secret)
    h.eq(dec.dialectId, 3)

    handler('as teleportuj cos tam')
    h.eq(#sent, 1)
    h.eq(printed[1], m.translate('error.unknownCarrier', { token = 'teleportuj', valid = table.concat({ 'szepnij', 'powiedz', 'ppowiedz', 'krzyknij', 'pkrzyknij', "'", '"' }, ' ') }, 'pl'))

    local dSep = s.decideSend('szepnij ob_102 tresc; druga czesc #hasz', 'open', deps)
    h.eq(dSep.kind, 'game')
    assert(not dSep.wire:find('[;#]'))
    h.eq(decodeTail(dSep.command, 'szepnij ob_102 ').dec.text, 'tresc; druga czesc #hasz')
  end },

  { name = "getObjects throwing exception does not break plain speech or single-word szepnij", fn = function()
    local deps, sent = makeDeps({ objectsThrow = true })
    local handler = s.createAsAshHandler(deps)
    handler('as powiedz nadal dziala')
    handler('as szepnij karczmarzowi i to dziala')
    h.eq(#sent, 2)
    h.eq(decodeTail(sent[2], 'szepnij karczmarzowi ').dec.text, 'i to dziala')
  end },

  { name = "separators ; and # in recipient or adverb refused locally without fetching key", fn = function()
    local deps, sent, printed, keyCalls = makeDeps()
    for _, args in ipairs({
      'szepnij karcz;powiedz tresc', 'powiedz do karcz;krzyknij tresc', "' do karcz;krzyknij tresc",
      'szepnij karcz#taj tresc', 'powiedz do karcz#taj tresc',
    }) do
      h.deepEq(s.decideSend(args, 'open', deps), { kind = 'refuse', message = s.TARGET_REFUSAL_MSG })
    end
    local sepPlain = {
      { 'ppowiedz wes;olo do karczmarza tresc', 'wes;olo do karczmarza tresc' },
      { 'pkrzyknij wes#olo tresc', 'wes#olo tresc' },
      { '"wes#olo do karczmarza tresc', 'wes#olo do karczmarza tresc' },
    }
    for _, row in ipairs(sepPlain) do
      local dOpen = s.decideSend(row[1], 'open', deps)
      h.eq(dOpen.kind, 'game', row[1])
      h.eq(dOpen.adverb, nil)
      h.eq(dOpen.recipient, nil)
      h.eq(dOpen.text, row[2])
    end
    h.eq(keyCalls(), 0, 'open mode never fetches key')
    for _, row in ipairs(sepPlain) do
      local dKey = s.decideSend(row[1], 'keyed', deps)
      h.eq(dKey.kind, 'game', row[1] .. ' keyed')
      h.eq(dKey.adverb, nil)
      h.eq(dKey.recipient, nil)
      h.eq(dKey.text, row[2])
    end
    for _, c in ipairs({ 'as szepnij karcz;krzyknij tresc', 'as ppowiedz wes;olo do karczmarza tresc' }) do
      h.eq(s.createAsAshHandler(deps)(c), true)
    end
    h.eq(#sent, 1, 'only valid carrier adverb-less speech is sent; separator recipient refused')
    h.eq(keyCalls(), 3, 'only the 3 explicit keyed probes fetched key')
    h.eq(#printed, 1)
    h.eq(printed[1], s.TARGET_REFUSAL_MSG)
  end },

  { name = "bare as/ash, empty and whitespace args give ASCII NO_CONTENT_MSG", fn = function()
    local deps, sent, printed, keyCalls = makeDeps()
    local handler = s.createAsAshHandler(deps)
    for _, mode in ipairs({ 'open', 'keyed' }) do
      for _, args in ipairs({ '', '   ' }) do
        h.deepEq(s.decideSend(args, mode, deps), { kind = 'refuse', message = s.NO_CONTENT_MSG })
      end
    end
    for _, c in ipairs({ 'as', 'ash', 'as   ', 'ash\t' }) do h.eq(handler(c), true) end
    h.deepEq(printed, { s.NO_CONTENT_MSG, s.NO_CONTENT_MSG, s.NO_CONTENT_MSG, s.NO_CONTENT_MSG })
    h.eq(#sent, 0)
    h.eq(keyCalls(), 0)
  end },

  { name = "do case-insensitive at positions 0 and 1 (does not fall into room speech without do)", fn = function()
    local deps = makeDeps()
    for _, row in ipairs({
      { 'powiedz DO karczmarza tresc', 'powiedz do karczmarza ' },
      { 'powiedz Do karczmarza tresc', 'powiedz do karczmarza ' },
      { "' DO karczmarza tresc", "' do karczmarza " },
    }) do
      local d = s.decideSend(row[1], 'open', deps)
      h.eq(d.kind, 'game', row[1])
      h.eq(d.recipient, 'do karczmarza')
      h.eq(decodeTail(d.command, row[2]).dec.text, 'tresc')
    end
    for _, row in ipairs({
      { 'ppowiedz DO karczmarza tresc', 'ppowiedz do karczmarza ', nil, 'do karczmarza', 'tresc' },
      { 'ppowiedz wesolo DO karczmarza tresc', 'ppowiedz wesolo do karczmarza ', 'wesolo', 'do karczmarza', 'tresc' },
      { '" wesolo Do karczmarza tresc', '" wesolo do karczmarza ', 'wesolo', 'do karczmarza', 'tresc' },
      { 'ppowiedz Wesolo DO karczmarza tresc', 'ppowiedz ', nil, nil, 'Wesolo DO karczmarza tresc' },
      { '" Wesolo Do karczmarza tresc', '" ', nil, nil, 'Wesolo Do karczmarza tresc' },
    }) do
      local d = s.decideSend(row[1], 'open', deps)
      h.eq(d.kind, 'game', row[1])
      h.eq(d.adverb, row[3], row[1])
      h.eq(d.recipient, row[4], row[1])
      h.eq(d.text, row[5], row[1])
      h.eq(decodeTail(d.command, row[2]).dec.text, row[5])
    end
  end },

  { name = "handler prints send failure on false/throw from sendQuiet and internal error without throwing", fn = function()
    local fDeps, fSent, fPrint = makeDeps({ sendReturnsFalse = true })
    h.eq(s.createAsAshHandler(fDeps)('as powiedz proba'), true)
    h.deepEq(fPrint, { s.SEND_FAIL_MSG })
    h.eq(#fSent, 0)

    local tDeps, tSent, tPrint = makeDeps({ sendThrows = true })
    h.eq(s.createAsAshHandler(tDeps)('as powiedz proba'), true)
    h.deepEq(tPrint, { s.SEND_FAIL_MSG })

    local innerDeps, _, iPrint = makeDeps()
    innerDeps.hasPassphrase = function() error('internal') end
    h.eq(s.createAsAshHandler(innerDeps)('as powiedz proba'), true)
    h.deepEq(iPrint, { s.SEND_ERROR_MSG })

    local throwGet = makeDeps()
    throwGet.getOdmianaForms = function() error('boom') end
    h.eq(s.createAsAshHandler(throwGet)('as szepnij szaremu tresc'), true)
    for _, msg in ipairs({ s.SEND_FAIL_MSG, s.SEND_ERROR_MSG }) do h.assertAsciiText(msg) end
  end },

  { name = "stem match in www: multi-word inflected description matched synchronously on cold cache without odmien queries", fn = function()
    local objects = {
      { num = 1, desc = 'Andrzej' }, { num = 2, desc = 'wielkouchy cichy elf' },
      { num = 3, desc = 'stary karczmarz' }, { num = 4, desc = 'stary zbrojmistrz' },
    }
    local deps, sent = makeDeps({ objects = objects, getOdmianaForms = function() return nil end })
    local b = s.decideSend('szepnij wielkouchemu cichemu elfowi halo swiat', 'open', deps)
    h.eq(b.kind, 'game')
    h.eq(b.recipient, 'wielkouchemu cichemu elfowi')
    h.eq(b.text, 'halo swiat')
    local c = s.decideSend('powiedz do wielkouchego cichego elfa halo', 'open', deps)
    h.eq(c.recipient, 'do wielkouchego cichego elfa')
    local d = s.decideSend('ppowiedz wesolo do wielkouchego cichego elfa halo', 'open', deps)
    h.eq(d.adverb, 'wesolo')
    h.eq(d.recipient, 'do wielkouchego cichego elfa')
    local spaced = s.decideSend('szepnij Wielkouchemu  cichemu Elfowi   halo swiat', 'open', deps)
    h.eq(spaced.recipient, 'Wielkouchemu cichemu Elfowi')
    h.eq(spaced.text, 'halo swiat')
    local twoStar = s.decideSend('szepnij staremu karczmarzowi halo', 'open', deps)
    h.eq(twoStar.recipient, 'staremu karczmarzowi')
    h.eq(twoStar.text, 'halo')
    h.eq(#sent, 0, 'decideSend itself never sends')
  end },

  { name = "stem match non-empty content condition, identical desc, missing shortcut/avatar and ob_ priority", fn = function()
    local objects = {
      { num = 1, desc = 'szary karczmarz' }, { num = 2, desc = 'szary karczmarz' },
      { num = 900, desc = 'wlasna postac', avatar = true },
    }
    local deps = makeDeps({ objects = objects, getOdmianaForms = function() return nil end })
    local dup = s.decideSend('szepnij szaremu karczmarzowi halo', 'open', deps)
    h.eq(dup.recipient, 'szaremu karczmarzowi')
    local cold = makeDeps({ objects = { { num = 9, desc = 'wielkouchy cichy elf' } }, getOdmianaForms = function() return nil end })
    for _, args in ipairs({ 'szepnij wielkouchy cichy elf', 'szepnij wielkouchemu' }) do
      local d = s.decideSend(args, 'open', cold)
      h.eq(d.kind, 'refuse', args)
      h.eq(d.message, s.TARGET_REFUSAL_MSG)
    end
    local ob = s.decideSend('szepnij ob_2 wielkouchemu cichemu elfowi halo', 'open', deps)
    h.eq(ob.recipient, 'ob_2')
    h.eq(ob.text, 'wielkouchemu cichemu elfowi halo')
  end },

  { name = "keyed ash refuses without sending when CSPRNG unavailable or nonce generator returns bad length", fn = function()
    local deps, sent, printed = makeDeps({ hasCsprng = function() return false end })
    h.eq(s.createAsAshHandler(deps)('ash powiedz tajne'), true)
    h.eq(#sent, 0)
    h.eq(printed[1], s.NO_CSPRNG_MSG)
    h.assertAsciiText(printed[1])

    local deps2, sent2, printed2 = makeDeps({ rng = function(n) return string.rep('x', n - 1) end })
    h.eq(s.createAsAshHandler(deps2)('ash powiedz tajne'), true)
    h.eq(#sent2, 0)
    assert(#printed2 == 1)
    h.assertAsciiText(printed2[1])
  end },
}
