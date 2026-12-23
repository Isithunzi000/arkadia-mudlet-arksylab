local m = require("arksylab.messages")
local h = require("test_helpers")

return {
  { name = "resolveLocale maps only exact pl, everything else to en", fn = function()
    h.eq(m.resolveLocale("pl"), "pl")
    h.eq(m.resolveLocale("PL"), "en")
    h.eq(m.resolveLocale("en"), "en")
    h.eq(m.resolveLocale(nil), "en")
    h.eq(m.resolveLocale("de"), "en")
  end },

  { name = "catalog parity: every key exists in en and pl, values are strings", fn = function()
    local n = 0
    for k, v in pairs(m.MESSAGES.en) do
      assert(type(m.MESSAGES.pl[k]) == "string", "missing pl for " .. k)
      assert(type(v) == "string")
      n = n + 1
    end
    for k, v in pairs(m.MESSAGES.pl) do
      assert(type(m.MESSAGES.en[k]) == "string", "missing en for " .. k)
      assert(type(v) == "string")
    end
    assert(n >= 15)
  end },

  { name = "catalog values are pure ascii (game convention)", fn = function()
    for _, loc in ipairs(m.LOCALES) do
      for k, text in pairs(m.MESSAGES[loc]) do
        for i = 1, #text do
          local b = string.byte(text, i)
          assert(b == 10 or (b >= 32 and b <= 126), loc .. "/" .. k .. " has non-ascii")
        end
      end
    end
  end },

  { name = "translate resolves in en by default and in pl on request", fn = function()
    assert(m.translate("pass.set", {}, "en"):match("[Pp]assphrase"))
    assert(m.translate("pass.set", {}, "pl"):match("haslo"))
    h.eq(m.translate("pass.set", {}), m.translate("pass.set", {}, "en"))
  end },

  { name = "translate substitutes {param} placeholders", fn = function()
    assert(m.translate("dialect.set", { dialect = "elf" }, "en"):find("elf", 1, true))
    assert(m.translate("dialect.set", { dialect = "gnom" }, "pl"):find("gnom", 1, true))
    assert(m.translate("dialect.set", {}, "en"):find("{dialect}", 1, true))
  end },

  { name = "translate falls back pl -> en for a missing pl key, throws on unknown en key", fn = function()
    m.MESSAGES.pl["__probe"] = nil
    m.MESSAGES.en["__probe"] = nil
    h.eq(m.translate("__probe", {}, "pl"), nil)
    m.MESSAGES.en["__probe"] = "English fallback probe"
    h.eq(m.translate("__probe", {}, "pl"), "English fallback probe")
    m.MESSAGES.en["__probe"] = nil
    h.assertThrows(function() m.translate("__nope", {}, "en") end, "unknown message key")
  end },

  { name = "plural: english one/other, polish one/few/many", fn = function()
    h.eq(m.plural("en", 1, { "message", "messages" }), "message")
    h.eq(m.plural("en", 2, { "message", "messages" }), "messages")
    h.eq(m.plural("pl", 1, { "wiadomosc", "wiadomosci", "wiadomosci" }), "wiadomosc")
    h.eq(m.plural("pl", 2, { "wiadomosc", "wiadomosci", "wiadomosci" }), "wiadomosci")
    h.eq(m.plural("pl", 5, { "wiadomosc", "wiadomosci", "wiadomosci" }), "wiadomosci")
    h.eq(m.plural("pl", 12, { "x", "y", "z" }), "z")
    h.eq(m.plural("pl", 22, { "x", "y", "z" }), "y")
  end },

  { name = "send refusal messages carry their machine params", fn = function()
    local en = m.translate("error.overLimit", { mode = "keyed", max = 1214, actual = 5000 }, "en")
    assert(en:find("1214", 1, true) and en:find("5000", 1, true))
    local pl = m.translate("error.unknownCarrier", { token = "krzycz", valid = "szepnij ..." }, "pl")
    assert(pl:find("krzycz", 1, true))
  end },

  { name = "full help exists in both locales, localized command names, dynamic carriers", fn = function()
    local carriers = "szepnij, powiedz"
    for _, locale in ipairs(m.LOCALES) do
      local help = m.translate("help.full", { carriers = carriers }, locale)
      assert(help:find("/arksylab", 1, true))
      assert(help:find("as ", 1, true) or help:find(" as", 1, true))
      assert(help:find(carriers, 1, true))
      assert(not help:find("{carriers}", 1, true))
      assert(#help > 200)
    end
    local en = m.translate("help.full", { carriers = "x" }, "en")
    local pl = m.translate("help.full", { carriers = "x" }, "pl")
    assert(en:find("/arksylab pass ", 1, true))
    assert(pl:find("/arksylab haslo ", 1, true))
    assert(en:find("colors reset", 1, true))
    assert(pl:find("kolory reset", 1, true))
  end },

  { name = "passphrase texts describe per-character persistence, not session memory", fn = function()
    for _, loc in ipairs(m.LOCALES) do
      local set = m.translate("pass.set", {}, loc):lower()
      assert(not set:find("session", 1, true) and not set:find("sesji", 1, true))
      local help = m.translate("help.full", { carriers = "x" }, loc):lower()
      assert(not help:find("session memory", 1, true) and not help:find("pamiec sesji", 1, true))
    end
    assert(m.translate("pass.set", {}, "en"):find("character", 1, true))
    assert(m.translate("pass.set", {}, "pl"):find("postaci", 1, true))
  end },
}
