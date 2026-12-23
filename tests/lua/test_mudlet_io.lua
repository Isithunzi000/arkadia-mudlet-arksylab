local ioMod = require("arksylab.mudletIo")
local h = require("test_helpers")

local function u16(s)
  local n, i = 0, 1
  while i <= #s do
    local b = string.byte(s, i)
    if b < 0x80 then i = i + 1 elseif b < 0xE0 then i = i + 2 elseif b < 0xF0 then i = i + 3 else i = i + 4; n = n + 1 end
    n = n + 1
  end
  return n
end

local function makeDecision(over)
  over = over or {}
  local prefix = over.prefix or 'Alabaster mowi: '
  local wire = over.wire or 'abac adac'
  local lineText = prefix .. wire
  local replacement = over.replacement or 'w ArkSylab dialekt czlowiek: czesc'
  local dec = {
    action = 'replace', start = #prefix, ['end'] = #lineText,
    replacement = replacement, prefixText = prefix,
    lineText = lineText, colorHex = over.colorHex or '#35c4ff',
    mode = over.mode or 'open',
  }
  if over.alsoRaw ~= nil then dec.alsoRaw = over.alsoRaw end
  return dec
end

local function opsNames(stub)
  local out = {}
  for i, op in ipairs(stub.state.bufferOps) do out[#out + 1] = op.op end
  return out
end

return {
  { name = "default echo off replaces only payload in place with open color, exact op sequence and zero gag", fn = function(stub)
    local dec = makeDecision()
    stub.setBufferLine(dec.lineText)
    local ok = ioMod.applySpeechDecision(dec)
    assert(ok == true, 'applySpeechDecision should succeed')
    local names = opsNames(stub)
    h.deepEq(names, { 'selectSection', 'replace', 'selectSection', 'setFgColor', 'deselect' })
    local want = dec.prefixText .. dec.replacement
    h.eq(stub.state.bufferLine, want)
    h.eq(stub.state.deleteLineCount, 0)
    h.eq(stub.state.selection, nil, 'selection deselected at end')
    h.eq(stub.state.lastColoredRange.hex, '#35c4ff')
    h.eq(stub.state.lastColoredRange.from, u16(dec.prefixText))
    h.eq(stub.state.lastColoredRange.length, u16(dec.replacement))
    h.eq(#stub.state.cechoes, 0)
    h.eq(#stub.state.echoes, 0)
  end },

  { name = "keyed color and custom hex map to exact RGB values", fn = function(stub)
    local dec = makeDecision({ colorHex = '#b48cff' })
    stub.setBufferLine(dec.lineText)
    ioMod.applySpeechDecision(dec)
    h.eq(stub.state.lastColoredRange.hex, '#b48cff')
    h.eq(stub.state.lastColoredRange.r, 180)
    h.eq(stub.state.lastColoredRange.g, 140)
    h.eq(stub.state.lastColoredRange.b, 255)
    local r, g, b = ioMod.parseHexColor('#A1B2C3')
    h.eq(r, 161); h.eq(g, 178); h.eq(b, 195)
  end },

  { name = "invalid colorHex falls back to default open color without nil RGB", fn = function(stub)
    for _, bad in ipairs({ 'red', '#zzzzzz', '#12345', '' }) do
      local dec = makeDecision({ colorHex = bad })
      stub.setBufferLine(dec.lineText)
      h.eq(ioMod.applySpeechDecision(dec), true)
      h.eq(stub.state.lastColoredRange.hex, '#35c4ff')
    end
    local decNil = makeDecision()
    decNil.colorHex = nil
    stub.setBufferLine(decNil.lineText)
    h.eq(ioMod.applySpeechDecision(decNil), true)
    h.eq(stub.state.lastColoredRange.hex, '#35c4ff')
  end },

  { name = "UTF-16 columns used for selectSection with BMP diacritics and astral surrogate pair in prefix", fn = function(stub)
    local emoji = string.char(0xF0, 0x9F, 0x99, 0x82) -- U+1F642: 4 UTF-8 bytes, 2 UTF-16 units
    local prefix = string.char(0xC5, 0xBC, 0xC3, 0xB3) .. ' ' .. emoji .. ' mowi: '
    local dec = makeDecision({ prefix = prefix })
    stub.setBufferLine(dec.lineText)
    h.eq(ioMod.applySpeechDecision(dec), true)
    h.eq(stub.state.bufferOps[1].from, u16(prefix))
    h.eq(stub.state.bufferOps[1].length, u16('abac adac'))
    h.eq(stub.state.bufferLine, prefix .. dec.replacement)
  end },

  { name = "echo on (alsoRaw) keeps raw payload line and decoded text with exactly one embedded separator and colors decoded span", fn = function(stub)
    local dec = makeDecision({ alsoRaw = true })
    stub.setBufferLine(dec.lineText)
    h.eq(ioMod.applySpeechDecision(dec), true)
    local rawPart = 'abac adac'
    local expectedInsert = rawPart .. '\n' .. dec.replacement
    h.eq(stub.state.bufferOps[2].text, expectedInsert)
    h.eq(stub.state.bufferLine, dec.prefixText .. expectedInsert)
    local c = stub.state.lastColoredRange
    h.eq(c.from, u16(dec.prefixText) + u16(rawPart) + 1)
    h.eq(c.length, u16(dec.replacement))
    h.eq(stub.state.deleteLineCount, 0)
    h.eq(stub.state.selection, nil)
  end },

  { name = "CR and LF inside decoded replacement are sanitized so content cannot inject extra line breaks", fn = function(stub)
    local dec = makeDecision({ replacement = 'w ArkSylab: linia1\nPodrobiony prompt: ' .. string.char(13) .. 'koniec' })
    stub.setBufferLine(dec.lineText)
    h.eq(ioMod.applySpeechDecision(dec), true)
    assert(not stub.state.bufferLine:find('\n', 1, true), 'no newline in default replacement')
    assert(not stub.state.bufferLine:find('\r', 1, true), 'no CR in default replacement')

    local dec2 = makeDecision({ replacement = 'linia A\nlinia B', alsoRaw = true })
    dec2.lineText = dec2.prefixText .. 'wire\r\npart'
    dec2.lineText = dec2.lineText:gsub('\r\n', '')
    stub.setBufferLine(dec2.lineText)
    stub.clearBufferOps()
    h.eq(ioMod.applySpeechDecision(dec2), true)
    local ins = stub.state.bufferOps[2].text
    local _, nNl = ins:gsub('\n', '')
    h.eq(nNl, 1, 'only the intentional separator newline is present')
    assert(not ins:find('\r', 1, true))
  end },

  { name = "failed initial selectSection aborts without replace and cleans selection", fn = function(stub)
    local dec = makeDecision()
    stub.setBufferLine(dec.lineText)
    local replaced = 0
    local ok = ioMod.applySpeechDecision(dec, {
      selectSection = function() return false end,
      replace = function() replaced = replaced + 1 end,
      setFgColor = function() end,
      deselect = function() end,
    })
    h.eq(ok, false)
    h.eq(replaced, 0)
    h.eq(stub.state.bufferLine, dec.lineText, 'original line untouched')
  end },

  { name = "pass or nil decisions are ignored with zero buffer operations", fn = function(stub)
    h.eq(ioMod.applySpeechDecision(nil), false)
    h.eq(ioMod.applySpeechDecision({ action = 'pass' }), false)
    h.eq(ioMod.applySpeechDecision('tekst'), false)
    h.eq(#stub.state.bufferOps, 0)
    h.eq(stub.state.deleteLineCount, 0)
  end },

  { name = "printLine uses plain echo with single newline, never cecho HTML parsing", fn = function(stub)
    local ok = ioMod.printLine('Blad: nieznany token <red> #123456')
    h.eq(ok, true)
    h.eq(#stub.state.cechoes, 0)
    h.eq(#stub.state.echoes, 1)
    local txt = stub.state.echoes[1][1]
    assert(txt:find('<red>', 1, true) ~= nil, 'literal angle brackets preserved without cecho interpretation')
    assert(txt:sub(-1) == '\n')
  end },
}
