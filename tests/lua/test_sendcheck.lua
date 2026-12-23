local s = require("arksylab.sendcheck")
local f = require("arksylab.frame")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

return {
  { name = "checkCarrier accepts all profile carriers, case-insensitive", fn = function()
    for _, c in ipairs(ark.carrierCommands) do
      h.eq(s.checkCarrier(ark, c).ok, true, c)
      h.eq(s.checkCarrier(ark, c:upper()).ok, true, c)
    end
  end },

  { name = "checkCarrier rejects unknown tokens with the machine code", fn = function()
    local r = s.checkCarrier(ark, "krzycz")
    h.eq(r.ok, false)
    h.eq(r.code, s.SEND_ERRORS.UNKNOWN_CARRIER)
    h.eq(r.token, "krzycz")
    h.eq(r.valid, table.concat(ark.carrierCommands, " "))
  end },

  { name = "checkSend validates in order: carrier, passphrase, limit", fn = function()
    local small = ("x"):rep(10)
    h.deepEq(s.checkSend({ profile = ark, carrier = "powiedz", text = small, mode = "open", hasPassphrase = false }), { ok = true })
    local bad = s.checkSend({ profile = ark, carrier = "nope", text = small, mode = "open", hasPassphrase = false })
    h.eq(bad.code, s.SEND_ERRORS.UNKNOWN_CARRIER)
    local nopass = s.checkSend({ profile = ark, carrier = "powiedz", text = small, mode = "keyed", hasPassphrase = false })
    h.eq(nopass.ok, false)
    h.eq(nopass.code, s.SEND_ERRORS.KEYED_NEEDS_PASSPHRASE)
    local openMax = f.maxContentBytes("open")
    local over = s.checkSend({ profile = ark, carrier = "powiedz", text = ("x"):rep(openMax + 1), mode = "open", hasPassphrase = false })
    h.eq(over.code, s.SEND_ERRORS.OVER_LIMIT)
    h.eq(over.max, openMax)
    h.eq(over.actual, openMax + 1)
    local keyedMax = f.maxContentBytes("keyed")
    local at = s.checkSend({ profile = ark, carrier = "powiedz", text = ("x"):rep(keyedMax), mode = "keyed", hasPassphrase = true })
    h.eq(at.ok, true)
  end },

  { name = "buildSendLine assembles the full game command", fn = function()
    h.eq(s.buildSendLine({ profile = ark, mode = "open", carrier = "powiedz", recipient = nil, wire = "bubabaka" }), "as powiedz bubabaka")
    h.eq(s.buildSendLine({ profile = ark, mode = "keyed", carrier = "szepnij", recipient = "alabaster", wire = "bubabaka" }), "ash szepnij alabaster bubabaka")
  end },

  { name = "buildSendLine passes a typed adverb before the recipient", fn = function()
    h.eq(s.buildSendLine({ profile = ark, mode = "open", carrier = "ppowiedz", adverb = "wesolo", recipient = "do alabaster", wire = "bubabaka" }),
      "as ppowiedz wesolo do alabaster bubabaka")
    h.eq(s.buildSendLine({ profile = ark, mode = "keyed", carrier = '"', adverb = "cicho", wire = "bubabaka" }),
      'ash " cicho bubabaka')
    h.eq(s.buildSendLine({ profile = ark, mode = "open", carrier = "pkrzyknij", adverb = "glosno", recipient = nil, wire = "bubabaka" }),
      "as pkrzyknij glosno bubabaka")
  end },

  { name = "buildSendLine rejects an adverb for carriers without an adverb slot", fn = function()
    for _, carrier in ipairs({ "powiedz", "szepnij", "krzyknij", "'", "POWIEDZ" }) do
      h.assertThrows(function()
        s.buildSendLine({ profile = ark, mode = "open", carrier = carrier, adverb = "wesolo", wire = "x" })
      end, "adverb")
    end
  end },

  { name = "buildSendLine refuses an unknown mode", fn = function()
    h.assertThrows(function()
      s.buildSendLine({ profile = ark, mode = "nope", carrier = "powiedz", wire = "x" })
    end, "unknown mode")
  end },
}
