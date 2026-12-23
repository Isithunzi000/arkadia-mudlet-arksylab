local c = require("arksylab.commands")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local gp = require("arksylab.profile.generic")
local h = require("test_helpers")

return {
  { name = "arkadia profile reads char info from a gmcp request", fn = function()
    h.deepEq(ark.charInfoSource, { type = "gmcp", request = "char.info" })
  end },

  { name = "generic profile defaults to the same gmcp request source", fn = function()
    h.deepEq(gp.genericProfile.charInfoSource, { type = "gmcp", request = "char.info" })
  end },

  { name = "generic profile char info source is overridable per mud", fn = function()
    local p = gp.createGenericProfile({ charInfoSource = { type = "command", command = "look self", gag = true } })
    h.deepEq(p.charInfoSource, { type = "command", command = "look self", gag = true })
    local none = gp.createGenericProfile({ charInfoSource = { type = "none" } })
    h.deepEq(none.charInfoSource, { type = "none" })
  end },

  { name = "buildGmcpRequest returns exact wire bytes", fn = function()
    local bytes = c.buildGmcpRequest("char.info")
    assert(type(bytes) == "string", "GMCP request must be a binary string")
    local expected = string.char(255, 250, 201) .. "char.info" .. string.char(255, 240)
    h.eq(bytes, expected)
    local byteArr = {}
    for i = 1, #bytes do byteArr[i] = string.byte(bytes, i) end
    local expArr = { 255, 250, 201, 99, 104, 97, 114, 46, 105, 110, 102, 111, 255, 240 }
    h.deepEq(byteArr, expArr)
  end },

  { name = "buildGmcpRequest refuses an empty package name", fn = function()
    h.assertThrows(function() c.buildGmcpRequest("") end, "empty")
    h.assertThrows(function() c.buildGmcpRequest("  ") end, "empty")
  end },

  { name = "auto dialect fallback message exists in both locales", fn = function()
    assert(m.MESSAGES.en["dialect.fallback"] ~= nil)
    assert(m.MESSAGES.pl["dialect.fallback"] ~= nil)
    local en = m.translate("dialect.fallback", { dialect = "human" }, "en")
    assert(en:find("human", 1, true))
    local pl = m.translate("dialect.fallback", { dialect = "czlowiek" }, "pl")
    assert(pl:find("czlowiek", 1, true))
  end },

  { name = "profile locale is fixed per host; adverb carriers are declared", fn = function()
    h.eq(ark.locale, "pl")
    h.eq(gp.genericProfile.locale, "en")
    h.deepEq(ark.adverbCarriers, { "ppowiedz", "pkrzyknij", '"' })
    h.deepEq(gp.genericProfile.adverbCarriers, { "psay", "pshout", '"' })
  end },

  { name = "keyed display markers carry the pass tag in both host profiles", fn = function()
    h.eq(ark.markers.open, "w ArkSylab:")
    h.eq(ark.markers.keyed, "w ArkSylab (haslo):")
    h.eq(gp.genericProfile.markers.open, "in ArkSylab:")
    h.eq(gp.genericProfile.markers.keyed, "in ArkSylab (pass):")
  end },
}
