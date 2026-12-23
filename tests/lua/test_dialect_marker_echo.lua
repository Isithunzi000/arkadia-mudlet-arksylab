local idx = require("arksylab.index")
local s = require("arksylab.syllables")
local c = require("arksylab.commands")
local m = require("arksylab.messages")
local w = require("arksylab.width")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local gp = require("arksylab.profile.generic")
local h = require("test_helpers")

return {
  { name = "buildSpeechMarker: PL open and keyed names for all eight dialects", fn = function()
    local tables = s.loadDefaultDialects()
    local plOpen = { "czlowiek", "elf", "gnom", "krasnolud", "polelf", "ogr", "halfling", "mutant" }
    for id = 0, 7 do
      h.eq(idx.buildSpeechMarker(ark, "open", id, tables), "w ArkSylab dialekt " .. plOpen[id + 1] .. ":")
      h.eq(idx.buildSpeechMarker(ark, "keyed", id, tables), "w ArkSylab dialekt " .. plOpen[id + 1] .. " (haslo):")
    end
  end },

  { name = "buildSpeechMarker: EN open and keyed names from generic profile dialectNames", fn = function()
    local tables = s.loadDefaultDialects()
    for id = 0, 7 do
      local key = tables.byId[id].key
      local enName = gp.genericProfile.dialectNames[key]
      assert(enName)
      h.eq(idx.buildSpeechMarker(gp.genericProfile, "open", id, tables), "in ArkSylab dialect " .. enName .. ":")
      h.eq(idx.buildSpeechMarker(gp.genericProfile, "keyed", id, tables), "in ArkSylab dialect " .. enName .. " (pass):")
    end
    h.eq(idx.buildSpeechMarker(gp.genericProfile, "keyed", 4, tables), "in ArkSylab dialect half-elven (pass):")
  end },

  { name = "buildSpeechMarker: deterministic fallbacks for unknown dialectId, missing tables or missing name", fn = function()
    local tables = s.loadDefaultDialects()
    for _, badId in ipairs({ -1, 99, "0", 0 / 0 }) do
      h.eq(idx.buildSpeechMarker(ark, "open", badId, tables), ark.markers.open)
      h.eq(idx.buildSpeechMarker(ark, "keyed", badId, tables), ark.markers.keyed)
    end
    h.eq(idx.buildSpeechMarker(ark, "open", nil, tables), ark.markers.open)
    h.eq(idx.buildSpeechMarker(ark, "open", 0, nil), ark.markers.open)
    h.eq(idx.buildSpeechMarker(ark, "keyed", 0, {}), ark.markers.keyed)
    h.eq(idx.buildSpeechMarker(gp.genericProfile, "open", 2, nil), gp.genericProfile.markers.open)

    local noNames = h.shallowCopy(ark)
    noNames.dialectNames = nil
    h.eq(idx.buildSpeechMarker(noNames, "open", 4, tables), "w ArkSylab dialekt halfelf:")
    local partialNames = gp.createGenericProfile({ dialectNames = {} })
    h.eq(idx.buildSpeechMarker(partialNames, "keyed", 4, tables), "in ArkSylab dialect halfelf (pass):")
  end },

  { name = "processLine uses the dialect marker and preserves wire prefix byte for byte", fn = function()
    local tables = s.loadDefaultDialects()
    local codec = idx.createCodec({ tables = tables, profile = ark })
    local enc = codec.encodeForSend("czesc", { mode = "open", dialectId = 2 })
    for _, prefix in ipairs({ "Mowisz: ", "Szepczesz do krasnoluda: ", "X mowi : ", "Y mowi do ciebie: ", "Z krzyczy wesolo: " }) do
      local res = codec.processLine(prefix .. enc.wire, {})
      h.eq(res.matched, true)
      h.eq(res.line, prefix .. "w ArkSylab dialekt gnom: czesc")
      h.eq(res.mode, "open")
      h.eq(res.dialectId, 2)
      h.eq(res.content, "czesc")
    end
    local key = h.deriveKeyNative("dialekt-haslo")
    local kw = codec.encodeForSend("szept", { mode = "keyed", dialectId = 6, key = key, rng = h.rngSeq(77) })
    local kres = codec.processLine("Mowisz: " .. kw.wire, { key = key })
    h.eq(kres.line, "Mowisz: w ArkSylab dialekt halfling (haslo): szept")
    assert(type(codec.buildSpeechMarker) == "function")
    h.eq(codec.buildSpeechMarker("keyed", 6), "w ArkSylab dialekt halfling (haslo):")
  end },

  { name = "processLine on generic profile emits English dialect marker", fn = function()
    local codec = idx.createCodec({ tables = s.loadDefaultDialects(), profile = gp.genericProfile })
    local enc = codec.encodeForSend("hello", { mode = "open", dialectId = 1 })
    local res = codec.processLine("Borin mowi: " .. enc.wire, {})
    h.eq(res.matched, true)
    h.eq(res.line, "Borin mowi: in ArkSylab dialect elven: hello")
  end },

  { name = "command vocabulary exposes echo in EN and PL and matchCommand works", fn = function()
    h.eq(c.COMMAND_NAMES.en.echo, "echo")
    h.eq(c.COMMAND_NAMES.pl.echo, "echo")
    h.eq(c.commandName("echo", "pl"), "echo")
    h.eq(c.commandName("echo", "en"), "echo")
    assert(c.matchCommand("echo", "ECHO"))
    assert(not c.matchCommand("echo", "echoo"))
  end },

  { name = "parseEchoArgs parses status, set on/off (case-insensitive) and deterministic errors", fn = function()
    h.deepEq(c.parseEchoArgs({}), { action = "status" })
    h.deepEq(c.parseEchoArgs({ "on" }), { action = "set", enabled = true })
    h.deepEq(c.parseEchoArgs({ "ON" }), { action = "set", enabled = true })
    h.deepEq(c.parseEchoArgs({ "Off" }), { action = "set", enabled = false })
    h.deepEq(c.parseEchoArgs({ "off" }), { action = "set", enabled = false })
    h.deepEq(c.parseEchoArgs({ "maybe" }), { action = "error", code = "UNKNOWN_ECHO_ARG", token = "maybe" })
    h.deepEq(c.parseEchoArgs({ "on", "extra" }), { action = "error", code = "UNKNOWN_ECHO_ARG", token = "on extra" })
  end },

  { name = "echo and help messages render cleanly in EN and PL with no leftover placeholders", fn = function()
    for _, loc in ipairs({ "en", "pl" }) do
      local st = m.translate("echo.status", { state = "on" }, loc)
      assert(st:find("on", 1, true) and not st:find("{", 1, true))
      local err = m.translate("error.unknownEchoArg", { token = "badtoken" }, loc)
      assert(err:find("badtoken", 1, true) and err:find("on", 1, true) and err:find("off", 1, true) and not err:find("{", 1, true))
    end
    local plHelp = w.buildHelp(ark, "pl")
    assert(plHelp:find("/arksylab echo", 1, true) and plHelp:find("on|off", 1, true) and not plHelp:find("{", 1, true))
    local enHelp = w.buildHelp(gp.genericProfile, "en")
    assert(enHelp:find("/arksylab echo", 1, true) and not enHelp:find("{", 1, true))
    assert(not enHelp:find("width", 1, true) and not enHelp:find("szerokosc", 1, true))
  end },
}
