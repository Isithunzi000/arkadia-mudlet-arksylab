-- Regression tests for live-test issues 2 and 3: echo default on and full prefix on decoded line.
local stMod = require("arksylab.adapter.state")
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

return {
  { name = "echo defaults to on in fresh store and persisted off survives reload", fn = function()
    local store = h.makeMemStore()
    local st = stMod.createCharacterState({ store = store })
    h.eq(st.getEcho(), true, "echo must default to on when never configured")
    st.dispose()

    local storeOff = h.makeMemStore()
    storeOff:set("echo", false)
    local stOff = stMod.createCharacterState({ store = storeOff })
    h.eq(stOff.getEcho(), false, "explicit stored false must be respected")
    stOff.setEcho(true)
    h.eq(stOff.getEcho(), true)
    stOff.setEcho(false)
    stOff.reload()
    h.eq(stOff.getEcho(), false, "echo off persists across reload")
    stOff.dispose()

    local storeOn = h.makeMemStore()
    storeOn:set("echo", true)
    local stOn = stMod.createCharacterState({ store = storeOn })
    h.eq(stOn.getEcho(), true)
    stOn.dispose()
  end },

  { name = "alsoRaw exact insert text and color start for Mowisz and diacritic prefix", fn = function(stub)
    local wire = "abac adac"
    local rawLine = "Mowisz: " .. wire
    local rep = "w ArkSylab dialekt czlowiek: czesc"
    local dec = {
      action = "replace", start = 8, ["end"] = #rawLine, replacement = rep,
      prefixText = "Mowisz: ", lineText = rawLine, colorHex = "#35c4ff", mode = "open", alsoRaw = true,
    }
    stub.setBufferLine(rawLine)
    h.eq(ioMod.applySpeechDecision(dec), true)
    local expectedInsert = rawLine .. "\n" .. "Mowisz: " .. rep
    h.eq(stub.state.bufferOps[2].text, expectedInsert)
    h.eq(stub.state.bufferLine, expectedInsert)
    h.eq(stub.state.bufferOps[1].from, 0)
    h.eq(stub.state.bufferOps[1].length, u16(rawLine))
    h.eq(stub.state.lastColoredRange.from, u16(rawLine) + 1 + u16("Mowisz: "))
    h.eq(stub.state.lastColoredRange.length, u16(rep))
    h.eq(stub.state.deleteLineCount, 0)

    local dPrefix = string.char(0xC5, 0xBC, 0xC3, 0xB3) .. " mowi: "
    local raw2 = dPrefix .. wire
    local dec2 = {
      action = "replace", start = #dPrefix, ["end"] = #raw2, replacement = rep,
      prefixText = dPrefix, lineText = raw2, colorHex = "#b48cff", mode = "keyed", alsoRaw = true,
    }
    stub.setBufferLine(raw2)
    h.eq(ioMod.applySpeechDecision(dec2), true)
    h.eq(stub.state.bufferLine, raw2 .. "\n" .. dPrefix .. rep)
    h.eq(stub.state.lastColoredRange.from, u16(raw2) + 1 + u16(dPrefix))
    h.eq(stub.state.deleteLineCount, 0)
  end },

  { name = "zero length selection guards return false without touching buffer", fn = function(stub)
    local base = {
      action = "replace", start = 0, ["end"] = 0, replacement = "w ArkSylab: x",
      prefixText = "Mowisz: ", lineText = "Mowisz: ", colorHex = "#35c4ff", mode = "open",
    }
    h.eq(ioMod.applySpeechDecision(base), false, "payload length zero refused")
    local rawZero = {
      action = "replace", start = 0, ["end"] = 0, replacement = "w ArkSylab: x",
      prefixText = "", lineText = "", colorHex = "#35c4ff", mode = "open", alsoRaw = true,
    }
    h.eq(ioMod.applySpeechDecision(rawZero), false, "empty raw line refused")
    h.eq(#stub.state.bufferOps, 0)
  end },
}
