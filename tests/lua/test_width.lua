local w = require("arksylab.width")
local c = require("arksylab.commands")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local gp = require("arksylab.profile.generic")
local genericProfile = gp.genericProfile
local createGenericProfile = gp.createGenericProfile
local h = require("test_helpers")

local notifyEffects = function(effects)
  local out = {}
  for _, e in ipairs(effects) do if e.type == "notify" then out[#out + 1] = e end end
  return out
end

local textsOf = function(effects)
  local out = {}
  for i, e in ipairs(notifyEffects(effects)) do out[i] = w.renderWidthNotice(e) end
  return out
end

local function hasEffect(effects, pred)
  for _, e in ipairs(effects) do if pred(e) then return true end end
  return false
end

local function copyWith(s, field, value)
  local c2 = {}
  for k, v in pairs(s) do c2[k] = v end
  c2[field] = value
  return c2
end

local function bootWith(width, stored, profile)
  local s0 = w.createWidthState(profile or ark, stored or {})
  local r1 = w.reduceWidth(s0, { type = "start" })
  local r2 = w.reduceWidth(r1.state, { type = "gmcp", package = "char.options", payload = { screen_width = width, autocorrect = 1 } })
  return { afterStart = r1, afterFirstGmcp = r2 }
end

return {
  { name = "width command names exist in both locales and match bilingually", fn = function()
    h.eq(c.commandName("width", "pl"), "szerokosc")
    h.eq(c.commandName("width", "en"), "width")
    assert(c.matchCommand("width", "szerokosc"))
    assert(c.matchCommand("width", "width"))
    assert(c.matchCommand("width", "SZEROKOSC"))
    assert(c.matchCommand("width", "WIDTH"))
    assert(c.COMMAND_NAMES.en.width and c.COMMAND_NAMES.pl.width)
  end },

  { name = "parseWidthArgs handles empty (status), auto, reset and unknown tokens", fn = function()
    h.deepEq(c.parseWidthArgs({}), { action = "status" })
    h.deepEq(c.parseWidthArgs({ "auto" }), { action = "auto" })
    h.deepEq(c.parseWidthArgs({ "AUTO" }), { action = "auto" })
    h.deepEq(c.parseWidthArgs({ "reset" }), { action = "reset" })
    h.deepEq(c.parseWidthArgs({ "RESET" }), { action = "reset" })
    local bad = c.parseWidthArgs({ "foo" })
    h.eq(bad.action, "error")
    h.eq(bad.code, "UNKNOWN_WIDTH_ARG")
    h.eq(bad.token, "foo")
  end },

  { name = "arkadia profile ships widthControl; generic defaults to nil", fn = function()
    assert(ark.widthControl)
    h.deepEq(ark.widthControl, {
      gmcpPackage = "char.options", field = "screen_width", request = "char.options",
      setCommand = "opcje szerokosc {value}", autoValue = 0,
    })
    h.eq(genericProfile.widthControl, nil)
    h.eq(createGenericProfile().widthControl, nil)
  end },

  { name = "createGenericProfile accepts custom widthControl and validates it", fn = function()
    local custom = {
      gmcpPackage = "char.status", field = "wrap", request = nil,
      setCommand = "wrap {value}", autoValue = 1,
    }
    local p = createGenericProfile({ widthControl = custom })
    h.deepEq(p.widthControl, custom)
  end },

  { name = "validateWidthControl rejects malformed configs and accepts nil", fn = function()
    h.eq(w.validateWidthControl(nil), nil)
    h.assertThrows(function() w.validateWidthControl("nope") end)
    h.assertThrows(function() w.validateWidthControl({ field = "w", setCommand = "w {value}", autoValue = 0, gmcpPackage = "" }) end)
    h.assertThrows(function() w.validateWidthControl({ gmcpPackage = "g", field = "w", setCommand = "setwidth", autoValue = 0 }) end)
    h.assertThrows(function() w.validateWidthControl({ gmcpPackage = "g", field = "w", setCommand = "set {value}", autoValue = -1 }) end)
    h.assertThrows(function() w.validateWidthControl({ gmcpPackage = "g", field = "w", setCommand = "set {value}", autoValue = 1.5 }) end)
    h.assertThrows(function() w.validateWidthControl({ gmcpPackage = "g", field = "w", setCommand = "set {value}", autoValue = 0, request = 123 }) end)
  end },

  { name = "buildWidthSetCommand and readWidthFromGmcp handle partial packets safely", fn = function()
    local cfg = ark.widthControl
    h.eq(w.buildWidthSetCommand(cfg, 80), "opcje szerokosc 80")
    h.eq(w.buildWidthSetCommand(cfg, 0), "opcje szerokosc 0")
    h.assertThrows(function() w.buildWidthSetCommand(cfg, -5) end)
    h.assertThrows(function() w.buildWidthSetCommand(cfg, "0") end)
    h.eq(w.readWidthFromGmcp("char.options", { screen_width = 80 }, cfg), 80)
    h.eq(w.readWidthFromGmcp("Char.Options", { screen_width = 0 }, cfg), 0)
    h.eq(w.readWidthFromGmcp("char.options", { autocorrect = 0 }, cfg), nil)
    h.eq(w.readWidthFromGmcp("char.options", { screen_width = "80" }, cfg), nil)
    h.eq(w.readWidthFromGmcp("char.options", { screen_width = -1 }, cfg), nil)
    h.eq(w.readWidthFromGmcp("char.info", { screen_width = 80 }, cfg), nil)
    h.eq(w.readWidthFromGmcp("char.options", nil, cfg), nil)
    h.eq(w.readWidthFromGmcp("char.options", { screen_width = 80 }, nil), nil)
  end },

  { name = "startup auto saves original 80 once, sets 0, ignores own GMCP echo", fn = function()
    local b = bootWith(80)
    assert(hasEffect(b.afterStart.effects, function(e) return e.type == "gmcp-request" and e.package == "char.options" end))
    local s = b.afterFirstGmcp.state
    h.eq(s.mode, "auto")
    h.eq(s.originalWidth, 80)
    h.eq(s.pendingInternal, 0)
    h.eq(s.lastKnownWidth, 80)
    local persist = {}
    for _, e in ipairs(b.afterFirstGmcp.effects) do if e.type == "persist" then persist[#persist + 1] = e end end
    h.eq(#persist, 1)
    h.eq(persist[1].originalWidth, 80)
    assert(hasEffect(b.afterFirstGmcp.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 0" end))
    local applied = textsOf(b.afterFirstGmcp.effects)
    h.eq(#applied, 1)
    assert(applied[1]:find("80", 1, true))
    assert(not applied[1]:find("Warning", 1, true) and not applied[1]:find("Ostrzezenie", 1, true))

    local conf = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } })
    h.eq(conf.state.pendingInternal, nil)
    h.eq(conf.state.lastKnownWidth, 0)
    h.eq(#conf.effects, 0, "own GMCP echo produces no notice")

    local unrelated = w.reduceWidth(conf.state, { type = "gmcp", package = "char.options", payload = { autocorrect = 0 } })
    h.deepEq(unrelated.effects, {})
    local dup = w.reduceWidth(conf.state, { type = "gmcp", package = "char.options", payload = { screen_width = 0, autocorrect = 1 } })
    h.deepEq(dup.effects, {})
  end },

  { name = "manual width change in auto mode emits notice and wrap warning, never reverts", fn = function()
    local s = bootWith(80).afterFirstGmcp.state
    s = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } }).state
    local m1 = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 80 } })
    h.eq(m1.state.originalWidth, 80)
    h.eq(m1.state.externalOverride, true)
    assert(not hasEffect(m1.effects, function(e) return e.type == "send-command" end))
    local t1 = textsOf(m1.effects)
    h.eq(#t1, 1)
    assert(t1[1]:find("80", 1, true))
    assert(t1[1]:find("Ostrzezenie: szerokosc inna niz 0", 1, true))

    local m2 = w.reduceWidth(m1.state, { type = "gmcp", package = "Char.Options", payload = { screen_width = 100 } })
    local t2 = textsOf(m2.effects)
    h.eq(#t2, 1)
    assert(t2[1]:find("100", 1, true) and t2[1]:find("Ostrzezenie", 1, true))

    local m0 = w.reduceWidth(m2.state, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } })
    local t0 = textsOf(m0.effects)
    h.eq(#t0, 1)
    assert(not t0[1]:find("Ostrzezenie", 1, true))
  end },

  { name = "widthNeedsWarning treats non-zero and unknown as warning, zero as no warning", fn = function()
    h.eq(w.widthNeedsWarning(0), false)
    h.eq(w.widthNeedsWarning(40), true)
    h.eq(w.widthNeedsWarning(nil), true)
  end },

  { name = "session 2 trap: server kept width 0 without reset; stored original 80 survives and reset restores 80", fn = function()
    local s0 = w.createWidthState(ark, { mode = "auto", originalWidth = 80 })
    w.reduceWidth(s0, { type = "start" })
    local boot = w.reduceWidth(s0, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } })
    h.eq(boot.state.originalWidth, 80)
    assert(not hasEffect(boot.effects, function(e) return e.type == "send-command" end))
    local texts = textsOf(boot.effects)
    h.eq(#texts, 1)
    assert(texts[1]:find("80", 1, true) and not texts[1]:find("Ostrzezenie", 1, true))

    local r = w.reduceWidth(boot.state, { type = "command", action = "reset" })
    h.eq(r.state.mode, "off")
    h.eq(r.state.originalWidth, nil)
    assert(hasEffect(r.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 80" end))
    assert(hasEffect(r.effects, function(e) return e.type == "persist" and e.mode == "off" and e.originalWidth == nil end))
    local rt = textsOf(r.effects)
    h.eq(#rt, 1)
    assert(rt[1]:find("80", 1, true) and rt[1]:find("Ostrzezenie", 1, true))
  end },

  { name = "reset restoring non-zero original attaches wrap warning; restoring 0 does not", fn = function()
    local st80 = w.createWidthState(ark, { mode = "auto", originalWidth = 80 })
    st80.lastKnownWidth = 0; st80.baselineDone = true
    local r80 = w.reduceWidth(h.freezeTable(st80), { type = "command", action = "reset" })
    assert(textsOf(r80.effects)[1]:find("Ostrzezenie", 1, true))

    local st0 = w.createWidthState(ark, { mode = "auto", originalWidth = 0 })
    st0.lastKnownWidth = 0; st0.baselineDone = true
    local r0 = w.reduceWidth(h.freezeTable(st0), { type = "command", action = "reset" })
    assert(not textsOf(r0.effects)[1]:find("Ostrzezenie", 1, true))
    assert(hasEffect(r0.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 0" end))
  end },

  { name = "reset with no saved original sends no game command and warns only when width non-zero or unknown", fn = function()
    local sUnknown = w.createWidthState(ark, {})
    local rU = w.reduceWidth(sUnknown, { type = "command", action = "reset" })
    h.eq(rU.state.mode, "off")
    assert(not hasEffect(rU.effects, function(e) return e.type == "send-command" end))
    assert(textsOf(rU.effects)[1]:find("Ostrzezenie", 1, true))

    local r80 = w.reduceWidth(copyWith(sUnknown, "lastKnownWidth", 80), { type = "command", action = "reset" })
    assert(textsOf(r80.effects)[1]:find("Ostrzezenie", 1, true))
    local r0 = w.reduceWidth(copyWith(sUnknown, "lastKnownWidth", 0), { type = "command", action = "reset" })
    assert(not textsOf(r0.effects)[1]:find("Ostrzezenie", 1, true))
  end },

  { name = "mode off persists across sessions; non-zero width at startup warns once without touching game option", fn = function()
    local af = bootWith(80, { mode = "off", originalWidth = nil }).afterFirstGmcp
    h.eq(af.state.mode, "off")
    assert(not hasEffect(af.effects, function(e) return e.type == "send-command" end))
    local t = textsOf(af.effects)
    h.eq(#t, 1)
    assert(t[1]:sub(1, #"Ostrzezenie:") == "Ostrzezenie:")

    local m1 = w.reduceWidth(af.state, { type = "gmcp", package = "char.options", payload = { screen_width = 100 } })
    h.eq(#m1.effects, 0)
    local off0 = bootWith(0, { mode = "off" }).afterFirstGmcp
    h.eq(#textsOf(off0.effects), 0)

    local a = w.reduceWidth(m1.state, { type = "command", action = "auto" })
    h.eq(a.state.mode, "auto")
    assert(hasEffect(a.effects, function(e) return e.type == "persist" and e.mode == "auto" end))
    assert(hasEffect(a.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 0" end))
  end },

  { name = "bare command (status) reports mode, current and original with warning iff width non-zero or unknown", fn = function()
    local af = bootWith(80).afterFirstGmcp
    local sConfirmed = w.reduceWidth(af.state, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } }).state
    local t0 = textsOf(w.reduceWidth(sConfirmed, { type = "command", action = "status" }).effects)[1]
    assert(t0:find("0", 1, true) and not t0:find("Ostrzezenie", 1, true))
    local t80 = textsOf(w.reduceWidth(copyWith(sConfirmed, "lastKnownWidth", 80), { type = "command", action = "status" }).effects)[1]
    assert(t80:find("Ostrzezenie", 1, true))
    local tNil = textsOf(w.reduceWidth(copyWith(sConfirmed, "lastKnownWidth", nil), { type = "command", action = "status" }).effects)[1]
    assert(tNil:find("Ostrzezenie", 1, true))
  end },

  { name = "read timeout retries once then reports readFailed with warning and never blind-sets width", fn = function()
    local s0 = w.createWidthState(ark, {})
    local s1 = w.reduceWidth(s0, { type = "start" })
    local t1 = w.reduceWidth(s1.state, { type = "read-timeout" })
    assert(hasEffect(t1.effects, function(e) return e.type == "gmcp-request" end))
    h.eq(#textsOf(t1.effects), 0)
    local t2 = w.reduceWidth(t1.state, { type = "read-timeout" })
    local tx = textsOf(t2.effects)
    h.eq(#tx, 1)
    assert(tx[1]:find("GMCP", 1, true) and tx[1]:find("Ostrzezenie", 1, true))
    assert(not hasEffect(t2.effects, function(e) return e.type == "send-command" end))
    local t3 = w.reduceWidth(t2.state, { type = "read-timeout" })
    h.eq(#t3.effects, 0)

    local late = w.reduceWidth(t2.state, { type = "gmcp", package = "char.options", payload = { screen_width = 60 } })
    h.eq(late.state.originalWidth, 60)
    assert(hasEffect(late.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 0" end))
  end },

  { name = "set-timeout triggers GMCP recheck and warns when width is still non-zero", fn = function()
    local s = bootWith(80).afterFirstGmcp.state
    local to = w.reduceWidth(s, { type = "set-timeout" })
    h.eq(to.state.pendingInternal, nil)
    assert(hasEffect(to.effects, function(e) return e.type == "gmcp-request" end))
    local after = w.reduceWidth(to.state, { type = "gmcp", package = "char.options", payload = { screen_width = 80 } })
    local tx = textsOf(after.effects)
    h.eq(#tx, 1)
    assert(tx[1]:find("Ostrzezenie", 1, true))
  end },

  { name = "external width change during pending internal set causes no false manual notice once own echo confirms", fn = function()
    local s = bootWith(80).afterFirstGmcp.state
    local other = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 120 } })
    h.eq(#textsOf(other.effects), 0)
    local conf = w.reduceWidth(other.state, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } })
    h.eq(#conf.effects, 0)
    h.eq(conf.state.lastKnownWidth, 0)
  end },

  { name = "explicit auto after manual override re-applies 0 without overwriting saved original; unknown current width requests GMCP first", fn = function()
    local s = bootWith(80).afterFirstGmcp.state
    s = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 0 } }).state
    s = w.reduceWidth(s, { type = "gmcp", package = "char.options", payload = { screen_width = 100 } }).state
    local a = w.reduceWidth(s, { type = "command", action = "auto" })
    h.eq(a.state.originalWidth, 80)
    h.eq(a.state.externalOverride, false)
    assert(hasEffect(a.effects, function(e) return e.type == "send-command" and e.command == "opcje szerokosc 0" end))

    local fresh = w.createWidthState(ark, { mode = "off", originalWidth = nil })
    local a2 = w.reduceWidth(fresh, { type = "command", action = "auto" })
    assert(not hasEffect(a2.effects, function(e) return e.type == "send-command" end))
    assert(hasEffect(a2.effects, function(e) return e.type == "gmcp-request" end))
  end },

  { name = "widthControl nil: reducer returns unavailable notice and never touches game or GMCP", fn = function()
    local s0 = w.createWidthState(genericProfile, {})
    local started = w.reduceWidth(s0, { type = "start" })
    h.eq(#started.effects, 0)
    for _, ev in ipairs({
      { type = "command", action = "auto" },
      { type = "command", action = "reset" },
      { type = "command", action = "status" },
    }) do
      local r = w.reduceWidth(s0, ev)
      assert(not hasEffect(r.effects, function(e) return e.type == "send-command" or e.type == "gmcp-request" end))
      local t = textsOf(r.effects)
      h.eq(#t, 1)
      assert(t[1]:find("not supported", 1, true))
    end
    local pl = w.reduceWidth(w.createWidthState(createGenericProfile({ locale = "pl" })), { type = "command", action = "auto" })
    assert(textsOf(pl.effects)[1]:find("nie jest obslugiwane", 1, true))
  end },

  { name = "reducer never mutates its input state object", fn = function()
    local s = h.freezeTable(w.createWidthState(ark, {}))
    local r = w.reduceWidth(s, { type = "start" })
    assert(r.state ~= s)
  end },

  { name = "all width message keys exist in EN and PL, pure ASCII, identical placeholders", fn = function()
    local newKeys = {
      "width.applied", "width.already", "width.external", "width.restored", "width.noOriginal",
      "width.readFailed", "width.unavailable", "width.status", "width.modeAuto", "width.modeOff",
      "width.wrapWarn", "help.width",
    }
    local function placeholders(s)
      local set, out = {}, {}
      for name in s:gmatch("{(%w+)}") do
        if not set[name] then set[name] = true; out[#out + 1] = name end
      end
      table.sort(out)
      return out
    end
    for _, k in ipairs(newKeys) do
      assert(type(m.MESSAGES.en[k]) == "string", "en missing " .. k)
      assert(type(m.MESSAGES.pl[k]) == "string", "pl missing " .. k)
      for _, loc in ipairs(m.LOCALES) do
        local txt = m.MESSAGES[loc][k]
        for i = 1, #txt do
          local b = string.byte(txt, i)
          assert(b == 10 or (b >= 32 and b <= 126), loc .. "/" .. k .. " non-ascii")
        end
      end
      h.deepEq(placeholders(m.MESSAGES.en[k]), placeholders(m.MESSAGES.pl[k]), "placeholder mismatch " .. k)
    end
  end },

  { name = "every width message renders in EN and PL without leftover placeholders and warning appends correctly", fn = function()
    local newKeys = {
      "width.applied", "width.already", "width.external", "width.restored", "width.noOriginal",
      "width.readFailed", "width.unavailable", "width.status", "width.modeAuto", "width.modeOff",
      "width.wrapWarn", "help.width",
    }
    local params = { value = 80, original = 80, current = 80, cmd = "/arksylab", sub = "szerokosc", mode = "auto", autoValue = 0 }
    for _, k in ipairs(newKeys) do
      for _, loc in ipairs(m.LOCALES) do
        local p2 = h.shallowCopy(params)
        p2.sub = (loc == "pl") and "szerokosc" or "width"
        local out = m.translate(k, p2, loc)
        assert(#out > 0 and not out:find("{", 1, true) and not out:find("}", 1, true), loc .. "/" .. k .. " leftover braces")
      end
    end
    local effect = { key = "width.external", params = { value = 80, original = 80, cmd = "/arksylab", sub = "szerokosc" }, warn = true, locale = "pl" }
    local withWarn = w.renderWidthNotice(effect)
    assert(withWarn:find("Ostrzezenie: szerokosc inna niz 0", 1, true) and not withWarn:find("{", 1, true))
    local enParams = h.shallowCopy(effect.params); enParams.sub = "width"
    local enNoWarn = w.renderWidthNotice({ key = "width.external", params = enParams, warn = false, locale = "en" })
    assert(not enNoWarn:find("Warning:", 1, true) and enNoWarn:find("80", 1, true))
  end },

  { name = "buildHelp includes width section only when widthControl is configured, no braces left", fn = function()
    local enH = w.buildHelp(ark, "en")
    assert(enH:find("/arksylab width", 1, true) and not enH:find("{", 1, true))
    local plH = w.buildHelp(ark, "pl")
    assert(plH:find("/arksylab szerokosc", 1, true) and not plH:find("{", 1, true))
    local genH = w.buildHelp(genericProfile, "en")
    assert(not genH:find("width", 1, true) and not genH:find("szerokosc", 1, true) and not genH:find("{", 1, true))
    h.eq(genH, m.translate("help.full", { carriers = table.concat(genericProfile.carrierCommands, ", ") }, "en"))
    local customP = createGenericProfile({ widthControl = { gmcpPackage = "g", field = "w", request = nil, setCommand = "w {value}", autoValue = 5 } })
    assert(not w.buildWidthHelpBlock(customP, "en"):find("{autoValue}", 1, true))
    assert(w.buildHelp(customP, "en"):find("width auto", 1, true))
  end },

  { name = "adapter-loop integration: persist before send, GMCP echo round-trip, manual notice, status and reset", fn = function()
    local game = { screen_width = 80 }
    local store = {}
    local sentCommands, printed = {}, {}
    local s = w.createWidthState(ark, store)
    local events = { { type = "start" } }

    local function feed(ev)
      events[#events + 1] = ev
      while #events > 0 do
        local e0 = table.remove(events, 1)
        local r = w.reduceWidth(s, e0)
        s = r.state
        for _, e in ipairs(r.effects) do
          if e.type == "persist" then
            store.mode = e.mode
            store.originalWidth = e.originalWidth
          elseif e.type == "send-command" then
            h.eq(store.mode, s.mode, "persist executed before send-command (mode)")
            h.eq(store.originalWidth, s.originalWidth, "persist executed before send-command (original)")
            sentCommands[#sentCommands + 1] = e.command
            game.screen_width = tonumber(e.command:match("(%d+)$"))
            events[#events + 1] = { type = "gmcp", package = "char.options", payload = { screen_width = game.screen_width } }
          elseif e.type == "gmcp-request" then
            events[#events + 1] = { type = "gmcp", package = "char.options", payload = { screen_width = game.screen_width, autocorrect = 1 } }
          elseif e.type == "notify" then
            printed[#printed + 1] = w.renderWidthNotice(e)
          end
        end
      end
    end

    local first = table.remove(events, 1)
    feed(first)
    h.eq(game.screen_width, 0)
    h.deepEq(store, { mode = "auto", originalWidth = 80 })
    h.eq(s.pendingInternal, nil)
    h.eq(s.lastKnownWidth, 0)
    h.deepEq(sentCommands, { "opcje szerokosc 0" })
    h.eq(#printed, 1)
    assert(not printed[1]:find("Ostrzezenie", 1, true))

    feed({ type = "gmcp", package = "char.options", payload = { screen_width = 80 } })
    h.eq(#printed, 2)
    assert(printed[2]:find("Ostrzezenie:", 1, true))

    feed({ type = "command", action = c.parseWidthArgs({}).action })
    h.eq(#printed, 3)
    assert(printed[3]:find("80", 1, true) and printed[3]:find("Ostrzezenie:", 1, true))

    feed({ type = "command", action = c.parseWidthArgs({ "reset" }).action })
    h.eq(game.screen_width, 80)
    h.deepEq(store, { mode = "off" })
    assert(not w.buildHelp(ark, "pl"):find("{", 1, true))
  end },
}
