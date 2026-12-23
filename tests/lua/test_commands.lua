local c = require("arksylab.commands")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local gen = require("arksylab.profile.generic").genericProfile
local h = require("test_helpers")

return {
  { name = "command vocabulary: en and pl expose the same keys", fn = function()
    local enKeys, plKeys = {}, {}
    for k in pairs(c.COMMAND_NAMES.en) do enKeys[#enKeys + 1] = k end
    for k in pairs(c.COMMAND_NAMES.pl) do plKeys[#plKeys + 1] = k end
    table.sort(enKeys); table.sort(plKeys)
    h.deepEq(plKeys, enKeys)
    assert(#enKeys >= 9)
    for _, loc in ipairs({ "en", "pl" }) do
      for _, name in pairs(c.COMMAND_NAMES[loc]) do
        assert(name:match("^[a-z]+$"))
      end
    end
  end },

  { name = "command names: polish equivalents of the owner vocabulary", fn = function()
    h.eq(c.commandName("dialect", "pl"), "dialekt")
    h.eq(c.commandName("dialect", "en"), "dialect")
    h.eq(c.commandName("pass", "pl"), "haslo")
    h.eq(c.commandName("pass", "en"), "pass")
    h.eq(c.commandName("colors", "pl"), "kolory")
    h.eq(c.commandName("colors", "en"), "colors")
    h.eq(c.commandName("colorsOpen", "pl"), "otwarte")
    h.eq(c.commandName("colorsOpen", "en"), "open")
    h.eq(c.commandName("colorsKeyed", "pl"), "haslowe")
    h.eq(c.commandName("colorsKeyed", "en"), "keyed")
    h.eq(c.commandName("colorsReset", "pl"), "reset")
    h.eq(c.commandName("help", "pl"), "pomoc")
    h.eq(c.commandName("help", "en"), "help")
  end },

  { name = "matchCommand accepts both locales, case-insensitive", fn = function()
    assert(c.matchCommand("dialect", "dialekt"))
    assert(c.matchCommand("dialect", "DIALEKT"))
    assert(c.matchCommand("dialect", "dialect"))
    assert(not c.matchCommand("dialect", "dialekty"))
    assert(c.matchCommand("pass", "haslo"))
    assert(c.matchCommand("pass", "PASS"))
    assert(c.matchCommand("pass", "pass"))
    assert(not c.matchCommand("pass", "hasla"))
    assert(c.matchCommand("colors", "KOLORY"))
    assert(c.matchCommand("colorsReset", "reset"))
    assert(c.matchCommand("colorsOpen", "otwarte"))
    assert(c.matchCommand("colorsOpen", "open"))
    assert(c.matchCommand("help", "pomoc"))
    assert(not c.matchCommand("help", "pomidor"))
  end },

  { name = "parseColorsArgs: bare colors lists", fn = function()
    h.deepEq(c.parseColorsArgs({}), { action = "list" })
  end },

  { name = "parseColorsArgs: reset without any parameter", fn = function()
    h.deepEq(c.parseColorsArgs({ "reset" }), { action = "reset" })
    h.deepEq(c.parseColorsArgs({ "RESET" }), { action = "reset" })
  end },

  { name = "parseColorsArgs: no hex opens the picker", fn = function()
    h.deepEq(c.parseColorsArgs({ "otwarte" }), { action = "picker", scope = "open" })
    h.deepEq(c.parseColorsArgs({ "haslowe" }), { action = "picker", scope = "keyed" })
    h.deepEq(c.parseColorsArgs({ "open" }), { action = "picker", scope = "open" })
    h.deepEq(c.parseColorsArgs({ "keyed" }), { action = "picker", scope = "keyed" })
  end },

  { name = "parseColorsArgs: hex sets directly, normalized to lowercase", fn = function()
    h.deepEq(c.parseColorsArgs({ "otwarte", "#A1B2C3" }), { action = "set", scope = "open", hex = "#a1b2c3" })
    h.deepEq(c.parseColorsArgs({ "keyed", "#35c4ff" }), { action = "set", scope = "keyed", hex = "#35c4ff" })
  end },

  { name = "parseColorsArgs: malformed hex and unknown scope are machine errors", fn = function()
    h.deepEq(c.parseColorsArgs({ "otwarte", "red" }), { action = "error", code = "BAD_COLOR_HEX", color = "red" })
    h.deepEq(c.parseColorsArgs({ "otwarte", "#abc" }), { action = "error", code = "BAD_COLOR_HEX", color = "#abc" })
    h.deepEq(c.parseColorsArgs({ "zielone" }), { action = "error", code = "UNKNOWN_COLOR_SCOPE", token = "zielone" })
  end },

  { name = "carrier commands are profile-defined; the arkadia profile stays polish", fn = function()
    h.deepEq(ark.carrierCommands, { "szepnij", "powiedz", "ppowiedz", "krzyknij", "pkrzyknij", "'", '"' })
  end },

  { name = "the generic profile uses the english carrier set", fn = function()
    h.deepEq(gen.carrierCommands, { "whisper", "say", "psay", "shout", "pshout", "'", '"' })
  end },
}
