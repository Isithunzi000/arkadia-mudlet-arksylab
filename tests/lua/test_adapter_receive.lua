local r = require("arksylab.adapter.receive")
local idx = require("arksylab.index")
local syll = require("arksylab.syllables")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local codec = idx.createCodec({ tables = syll.loadDefaultDialects(), profile = ark })

local function makeDeps(over)
  over = over or {}
  local colors = over.colors or { open = '#35c4ff', keyed = '#b48cff' }
  return {
    profile = ark, codec = codec,
    getKey = over.getKey or function() return nil end,
    getDialectId = over.getDialectId or function() return 0 end,
    getColors = over.getColors or function() return { open = colors.open, keyed = colors.keyed } end,
    processLineFn = over.processLineFn,
  }
end

local function assertConsistentReplace(res, original)
  h.eq(res.action, 'replace')
  h.eq(res.lineText, original)
  assert(type(res.start) == 'number' and res.start % 1 == 0 and res.start >= 0)
  h.eq(res['end'], #original)
  h.eq(original:sub(1, res.start), res.prefixText)
  assert(#res.replacement > 0)
  h.eq(original:sub(1, res.start) .. res.replacement, res.prefixText .. res.marker .. ' ' .. res.content)
  h.eq(res.replacement, res.marker .. ' ' .. res.content)
end

return {
  { name = "open speech: replaces only payload span, preserves prefix byte-for-byte and open color", fn = function()
    local deps = makeDeps()
    local enc = codec.encodeForSend('Czesc Alabaster wielkie litery', { mode = 'open', dialectId = 0 })
    local prefix = 'Alabaster mowi: '
    local original = prefix .. enc.wire
    local res = r.decideSpeechLine(original, deps)
    assertConsistentReplace(res, original)
    h.eq(res.start, #prefix)
    h.eq(res.colorHex, '#35c4ff')
    h.eq(res.mode, 'open')
    h.eq(res.marker, 'w ArkSylab dialekt czlowiek:')
    h.eq(prefix .. res.replacement, prefix .. 'w ArkSylab dialekt czlowiek: Czesc Alabaster wielkie litery')
  end },

  { name = "prefix with phrases and space before colon preserved byte-for-byte, custom colors and dialect", fn = function()
    local deps = makeDeps({ getColors = function() return { open = '#101010', keyed = '#abcdef' } end })
    local enc = codec.encodeForSend('tajemnicza tresc', { mode = 'open', dialectId = 3 })
    local prefix = 'Mowisz do czarodzieja o dlugiej nazwie  : '
    local original = prefix .. enc.wire
    local res = r.decideSpeechLine(original, deps)
    assertConsistentReplace(res, original)
    h.eq(prefix .. res.replacement, prefix .. 'w ArkSylab dialekt krasnolud: tajemnicza tresc')
    h.eq(res.colorHex, '#101010')
  end },

  { name = "autocorrect and adverb token before wire", fn = function()
    local deps = makeDeps()
    local enc = codec.encodeForSend('wiadomosc z autokorekta', { mode = 'open', dialectId = 2 })
    local first = enc.wire:sub(1, 1):upper() .. enc.wire:sub(2) .. '.'
    local s1 = 'X mowi: ' .. first
    local r1 = r.decideSpeechLine(s1, deps)
    assertConsistentReplace(r1, s1)
    h.eq(s1:sub(1, r1.start) .. r1.replacement, 'X mowi: w ArkSylab dialekt gnom: wiadomosc z autokorekta')

    local enc2 = codec.encodeForSend('po przyslowku w srodku', { mode = 'open', dialectId = 0 })
    local s2 = 'Alabaster mowi: wesolo ' .. enc2.wire
    local r2 = r.decideSpeechLine(s2, deps)
    assertConsistentReplace(r2, s2)
    h.eq(r2.start, #'Alabaster mowi: ')
    h.eq(s2:sub(1, r2.start) .. r2.replacement, 'Alabaster mowi: w ArkSylab dialekt czlowiek: po przyslowku w srodku')
  end },

  { name = "keyed speech decodes only with matching key and keyed color; open works with key too", fn = function()
    local key = string.rep(string.char(9), 32)
    local wrongKey = string.rep(string.char(3), 32)
    local encK = codec.encodeForSend('tajna wiadomosc kluczowa', { mode = 'keyed', dialectId = 1, key = key, rng = h.rngSeq(9) })
    h.deepEq(r.decideSpeechLine('Alabaster szepcze: ' .. encK.wire, makeDeps({ getKey = function() return nil end })), { action = 'pass' })
    h.deepEq(r.decideSpeechLine('Alabaster szepcze: ' .. encK.wire, makeDeps({ getKey = function() return wrongKey end })), { action = 'pass' })
    local s3 = 'Alabaster szepcze: ' .. encK.wire
    local r3 = r.decideSpeechLine(s3, makeDeps({ getKey = function() return key end }))
    assertConsistentReplace(r3, s3)
    h.eq(r3.colorHex, '#b48cff')
    h.eq(r3.marker, 'w ArkSylab dialekt elf (haslo):')

    local encO = codec.encodeForSend('jawna mimo klucza', { mode = 'open', dialectId = 1 })
    local s4 = 'X mowi: ' .. encO.wire
    local r4 = r.decideSpeechLine(s4, makeDeps({ getKey = function() return key end }))
    h.eq(r4.action, 'replace')
    h.eq(s4:sub(1, r4.start) .. r4.replacement, 'X mowi: w ArkSylab dialekt elf: jawna mimo klucza')
  end },

  { name = "content with HTML stays literal raw string and module source has no I/O or UI sinks", fn = function()
    local deps = makeDeps()
    local evil = '<b>tescik</b> <img src=x onerror=alert(1)> <script>bad()</script> " \''
    local enc = codec.encodeForSend(evil, { mode = 'open', dialectId = 0 })
    local s1 = 'X mowi: ' .. enc.wire
    local res = r.decideSpeechLine(s1, deps)
    assertConsistentReplace(res, s1)
    h.eq(res.content, evil)
    assert(res.replacement:find('<b>tescik</b>', 1, true))
    local src = h.readFileBytes(h.testRoot() .. '/src/arksylab/adapter/receive.lua')
    for _, bad in ipairs({ 'innerHTML', 'cecho(', 'decho(', 'echo(', 'deleteLine(', 'io.open', 'loadstring', 'os.execute' }) do
      assert(not src:find(bad, 1, true), 'forbidden sink in receive.lua: ' .. bad)
    end
  end },

  { name = "non-matching lines, garbage, CRLF and random texts return pass without exception", fn = function()
    local deps = makeDeps()
    local samples = {
      '', 'Alabaster wchodzi na sale.', 'Szepnij komu co?', 'Do kogo chcesz sie odezwac?',
      'Odmien <kto/co>?', 'Mianownik: alabaster', 'Obce znaki ...', 'Slucham?', 'Ktos mowi: abc def ghi',
    }
    local seed = 1234567
    local function rnd() seed = (seed * 1103515245 + 12345) % 4294967296 return seed / 4294967296 end
    for i = 1, 500 do
      samples[#samples + 1] = 'cos ' .. tostring(math.floor(rnd() * 1e9)) .. ' mowi: ' .. tostring(rnd())
    end
    for _, str in ipairs(samples) do
      h.deepEq(r.decideSpeechLine(str, deps), { action = 'pass' }, str)
    end
    h.deepEq(r.decideSpeechLine(nil, deps), { action = 'pass' })
    h.deepEq(r.decideSpeechLine(false, deps), { action = 'pass' })
  end },

  { name = "inconsistent processLine output or throwing processLineFn returns pass", fn = function()
    local hostile = makeDeps({ processLineFn = function() return { matched = true, line = 'INNY PREFIKS: w ArkSylab: podmienione', mode = 'open', content = 'podmienione' } end })
    h.deepEq(r.decideSpeechLine('X mowi: jakakolwiek tresc', hostile), { action = 'pass' })
    local badMode = makeDeps({ processLineFn = function() return { matched = true, line = 'X mowi: w ArkSylab: t', mode = 'weird', content = 't' } end })
    h.deepEq(r.decideSpeechLine('X mowi: jakakolwiek tresc', badMode), { action = 'pass' })
    local throwing = makeDeps({ processLineFn = function() error('decode fail') end })
    h.deepEq(r.decideSpeechLine('X mowi: jakakolwiek tresc', throwing), { action = 'pass' })
    h.deepEq(r.decideSpeechLine('X mowi: ', makeDeps({ processLineFn = function() return { matched = false } end })), { action = 'pass' })
  end },

  { name = "alsoRaw set to true only when getEcho() returns true", fn = function()
    local depsOn = makeDeps({})
    depsOn.getEcho = function() return true end
    local enc = codec.encodeForSend('tekst', { mode = 'open', dialectId = 0 })
    local s1 = 'X mowi: ' .. enc.wire
    h.eq(r.decideSpeechLine(s1, depsOn).alsoRaw, true)
    local depsOff = makeDeps({})
    depsOff.getEcho = function() return false end
    h.eq(r.decideSpeechLine(s1, depsOff).alsoRaw, nil)
  end },
}
