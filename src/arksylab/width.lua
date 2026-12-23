-- Pure screen-width management logic (profile.widthControl).
-- Port of arksylab-js width.js for Lua 5.1. Zero I/O: returns { state = next, effects = {...} }.
-- JS null values are represented as absent (nil) fields in Lua tables.
-- reduceWidth never mutates its input state (copies explicit known fields, safe for frozen proxies).

local commandMod = require("arksylab.commands")
local messagesMod = require("arksylab.messages")

local M = {}

local function isNonNegInt(v)
  return type(v) == "number" and v % 1 == 0 and v >= 0
end

local function isNonEmptyTrimmedString(s)
  return type(s) == "string" and s:find("%S") ~= nil
end

function M.validateWidthControl(raw)
  if raw == nil then return nil end
  if type(raw) ~= "table" then
    error("invalid widthControl: expected an object or null", 2)
  end
  if not isNonEmptyTrimmedString(raw.gmcpPackage) then
    error("invalid widthControl: gmcpPackage must be a non-empty string", 2)
  end
  if not isNonEmptyTrimmedString(raw.field) then
    error("invalid widthControl: field must be a non-empty string", 2)
  end
  if raw.request ~= nil and not isNonEmptyTrimmedString(raw.request) then
    error("invalid widthControl: request must be a non-empty string or null", 2)
  end
  if type(raw.setCommand) ~= "string" or raw.setCommand:find("{value}", 1, true) == nil then
    error("invalid widthControl: setCommand must contain {value}", 2)
  end
  if not isNonNegInt(raw.autoValue) then
    error("invalid widthControl: autoValue must be a non-negative integer", 2)
  end
  return {
    gmcpPackage = raw.gmcpPackage,
    field = raw.field,
    request = raw.request,
    setCommand = raw.setCommand,
    autoValue = raw.autoValue,
  }
end

function M.buildWidthSetCommand(config, value)
  if type(config) ~= "table" or type(config.setCommand) ~= "string"
      or config.setCommand:find("{value}", 1, true) == nil then
    error("width config is missing or has no {value} template", 2)
  end
  if not isNonNegInt(value) then
    error("width value must be a non-negative integer", 2)
  end
  return (config.setCommand:gsub("{value}", function() return tostring(value) end))
end

function M.readWidthFromGmcp(packageName, payload, config)
  if not config or type(packageName) ~= "string" then return nil end
  if packageName:lower() ~= config.gmcpPackage:lower() then return nil end
  if type(payload) ~= "table" or #payload > 0 then return nil end
  local v = rawget(payload, config.field)
  if v == nil then v = payload[config.field] end
  if isNonNegInt(v) then return v end
  return nil
end

function M.widthNeedsWarning(width)
  return width ~= 0
end

function M.createWidthState(profile, stored)
  stored = stored or {}
  local locale = (profile.locale == "pl") and "pl" or "en"
  return {
    widthControl = M.validateWidthControl(profile.widthControl),
    locale = locale,
    cmd = (type(profile.command) == "string" and profile.command ~= "") and profile.command or "/arksylab",
    sub = commandMod.commandName("width", locale),
    mode = (stored.mode == "off") and "off" or "auto",
    originalWidth = isNonNegInt(stored.originalWidth) and stored.originalWidth or nil,
    lastKnownWidth = nil,
    pendingInternal = nil,
    externalOverride = false,
    baselineDone = false,
    pendingRead = false,
    readAttempts = 0,
    recheckPending = false,
    offWarned = false,
  }
end

local STATE_FIELDS = {
  "widthControl", "locale", "cmd", "sub", "mode", "originalWidth",
  "lastKnownWidth", "pendingInternal", "externalOverride", "baselineDone",
  "pendingRead", "readAttempts", "recheckPending", "offWarned",
}

local function notifyOf(s, key, extra, warn)
  local params = { cmd = s.cmd, sub = s.sub }
  for k, v in pairs(extra) do params[k] = v end
  return { type = "notify", key = key, params = params, warn = not not warn, locale = s.locale }
end

local function gmcpRequestEffect(s)
  return { type = "gmcp-request", package = s.widthControl.request }
end

local function applyAuto(draft, effects)
  local original = (draft.originalWidth ~= nil) and draft.originalWidth or draft.lastKnownWidth
  if draft.originalWidth == nil then draft.originalWidth = original end
  if draft.lastKnownWidth ~= draft.widthControl.autoValue then
    draft.pendingInternal = draft.widthControl.autoValue
    effects[#effects + 1] = {
      type = "send-command",
      command = M.buildWidthSetCommand(draft.widthControl, draft.widthControl.autoValue),
    }
    effects[#effects + 1] = notifyOf(draft, "width.applied",
      { value = draft.widthControl.autoValue, original = original }, false)
  else
    effects[#effects + 1] = notifyOf(draft, "width.already",
      { value = draft.widthControl.autoValue, original = original }, false)
  end
  draft.externalOverride = false
end

function M.reduceWidth(state, event)
  local nextState = {}
  for _, k in ipairs(STATE_FIELDS) do nextState[k] = state[k] end
  local effects = {}
  local function finish()
    if nextState.mode ~= state.mode or nextState.originalWidth ~= state.originalWidth then
      table.insert(effects, 1, { type = "persist", mode = nextState.mode, originalWidth = nextState.originalWidth })
    end
    return { state = nextState, effects = effects }
  end

  local evType = event.type

  if evType == "start" then
    if not nextState.widthControl then return finish() end
    nextState.pendingRead = true
    nextState.readAttempts = 1
    effects[#effects + 1] = gmcpRequestEffect(nextState)
    return finish()
  end

  if evType == "read-timeout" then
    if not nextState.widthControl or not state.pendingRead then return finish() end
    if state.readAttempts < 2 then
      nextState.readAttempts = state.readAttempts + 1
      nextState.pendingRead = true
      effects[#effects + 1] = gmcpRequestEffect(nextState)
      return finish()
    end
    nextState.pendingRead = false
    if state.recheckPending then
      nextState.recheckPending = false
      if nextState.mode == "auto" then nextState.externalOverride = true end
      effects[#effects + 1] = notifyOf(nextState, "width.readFailed", {}, true)
    elseif not state.baselineDone then
      effects[#effects + 1] = notifyOf(nextState, "width.readFailed", {}, true)
    end
    return finish()
  end

  if evType == "set-timeout" then
    if not nextState.widthControl or state.pendingInternal == nil then return finish() end
    nextState.pendingInternal = nil
    nextState.recheckPending = true
    nextState.pendingRead = true
    nextState.readAttempts = 1
    effects[#effects + 1] = gmcpRequestEffect(nextState)
    return finish()
  end

  if evType == "gmcp" then
    local wc = nextState.widthControl
    local w = M.readWidthFromGmcp(event.package, event.payload, wc)
    if w == nil then return finish() end

    if not state.baselineDone then
      nextState.baselineDone = true
      nextState.pendingRead = false
      nextState.lastKnownWidth = w
      if nextState.mode == "off" then
        if w ~= 0 and not state.offWarned then
          nextState.offWarned = true
          effects[#effects + 1] = notifyOf(nextState, "width.wrapWarn", {}, false)
        end
        return finish()
      end
      applyAuto(nextState, effects)
      return finish()
    end

    if state.recheckPending then
      nextState.recheckPending = false
      nextState.pendingRead = false
      nextState.lastKnownWidth = w
      if nextState.mode == "auto" and w ~= wc.autoValue then
        nextState.externalOverride = true
        local orig = (nextState.originalWidth ~= nil) and nextState.originalWidth or w
        effects[#effects + 1] = notifyOf(nextState, "width.external", { value = w, original = orig }, w ~= 0)
      end
      return finish()
    end

    if state.pendingInternal ~= nil then
      nextState.lastKnownWidth = w
      if w == state.pendingInternal then nextState.pendingInternal = nil end
      return finish()
    end

    nextState.lastKnownWidth = w
    if w == state.lastKnownWidth then return finish() end
    if nextState.mode == "off" then return finish() end
    nextState.externalOverride = true
    local orig = (nextState.originalWidth ~= nil) and nextState.originalWidth or w
    effects[#effects + 1] = notifyOf(nextState, "width.external", { value = w, original = orig }, w ~= 0)
    return finish()
  end

  if evType == "command" then
    if not nextState.widthControl then
      effects[#effects + 1] = notifyOf(nextState, "width.unavailable", {}, false)
      return finish()
    end
    if event.action == "status" then
      local modeLabel = messagesMod.translate((state.mode == "auto") and "width.modeAuto" or "width.modeOff", {}, state.locale)
      effects[#effects + 1] = notifyOf(nextState, "width.status", {
        mode = modeLabel,
        current = (state.lastKnownWidth == nil) and "-" or state.lastKnownWidth,
        original = (state.originalWidth == nil) and "-" or state.originalWidth,
      }, state.lastKnownWidth ~= 0)
      return finish()
    end
    if event.action == "auto" then
      nextState.mode = "auto"
      nextState.externalOverride = false
      if nextState.lastKnownWidth == nil then
        nextState.baselineDone = false
        nextState.pendingRead = true
        nextState.readAttempts = 1
        effects[#effects + 1] = gmcpRequestEffect(nextState)
        return finish()
      end
      applyAuto(nextState, effects)
      return finish()
    end
    if event.action == "reset" then
      nextState.mode = "off"
      nextState.externalOverride = false
      nextState.baselineDone = true
      nextState.pendingInternal = nil
      nextState.pendingRead = false
      nextState.recheckPending = false
      nextState.offWarned = true
      if state.originalWidth ~= nil then
        local orig = state.originalWidth
        nextState.originalWidth = nil
        effects[#effects + 1] = { type = "send-command", command = M.buildWidthSetCommand(nextState.widthControl, orig) }
        effects[#effects + 1] = notifyOf(nextState, "width.restored", { value = orig, original = orig }, orig ~= 0)
      else
        effects[#effects + 1] = notifyOf(nextState, "width.noOriginal", {}, state.lastKnownWidth ~= 0)
      end
      return finish()
    end
    return finish()
  end

  return finish()
end

function M.renderWidthNotice(effect)
  local base = messagesMod.translate(effect.key, effect.params or {}, effect.locale)
  if not effect.warn then return base end
  return base .. " " .. messagesMod.translate("width.wrapWarn", {}, effect.locale)
end

function M.buildWidthHelpBlock(profile, locale)
  if locale == nil then locale = profile.locale end
  if not profile.widthControl then return messagesMod.translate("width.unavailable", {}, locale) end
  return messagesMod.translate("help.width", {
    cmd = (profile.command ~= nil and profile.command ~= "") and profile.command or "/arksylab",
    sub = commandMod.commandName("width", locale),
    autoValue = profile.widthControl.autoValue,
  }, locale)
end

function M.buildHelp(profile, locale)
  if locale == nil then locale = profile.locale end
  local carriers = profile.carrierCommands or {}
  local base = messagesMod.translate("help.full", {
    carriers = table.concat(carriers, ", "),
  }, locale)
  if not profile.widthControl then return base end
  return base .. "\n" .. M.buildWidthHelpBlock(profile, locale)
end

return M
