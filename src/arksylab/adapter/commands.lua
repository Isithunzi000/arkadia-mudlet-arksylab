-- /arksylab plugin command handling (port of www commands.js).
-- All in-game printed strings are pure ASCII (no diacritics). Zero direct client I/O:
-- output, width controller, color picker and dialect-auto callbacks are injected.

local coreCmd = require('arksylab.commands')
local messagesMod = require('arksylab.messages')
local widthMod = require('arksylab.width')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

local DEFAULT_VALID_COLOR_SCOPES = 'open, keyed, otwarte, haslowe, reset'
local DEFAULT_VALID_DIALECTS = 'auto, czlowiek, elf, polelf, ogr, gnom, krasnolud, halfling, mutant'
local USAGE_PASS = 'Uzycie: /arksylab haslo <haslo> albo /arksylab haslo reset.'

local function trim(s)
  return (tostring(s or ''):match('^%s*(.-)%s*$'))
end

local function splitLines(text)
  local out = {}
  for line in (tostring(text) .. '\n'):gmatch('(.-)\n') do out[#out + 1] = line end
  return out
end

function M.createCommandState(state, dialectAuto)
  local cs = {}
  function cs.getPassStateLabel() return state.passStateLabel() end
  function cs.getColors() return state.getColors() end
  function cs.getEcho() return state.getEcho() end
  function cs.setEcho(v) return state.setEcho(v) end
  function cs.getDialectName() return state.getDialectName() end
  function cs.getDialectMode() return state.getDialectMode() end
  function cs.getDialectId() return state.getDialectId() end
  function cs.getRace() return state.getRace() end
  function cs.setPassphrase(v, onDone) return state.setPassphrase(v, onDone) end
  function cs.getPassphrase() return state.getPassphrase() end
  function cs.isDerivingKey() return state.isDerivingKey() end
  function cs.resetPassphrase() state.resetPassphrase() end
  function cs.setColor(scope, hex) return state.setColor(scope, hex) end
  function cs.resetColors() return state.resetColors() end
  function cs.setDialectManual(race)
    local r = state.setDialectManual(race)
    if r and r.ok and dialectAuto and dialectAuto.cancelPending then dialectAuto.cancelPending() end
    return r
  end
  return cs
end

function M.formatDialectStatusLabel(state)
  if state.getDialectMode() == 'auto' and state.getRace() ~= nil then
    return state.getDialectName() .. ' (auto)'
  end
  return state.getDialectName()
end

local function printText(deps, text)
  for _, line in ipairs(splitLines(text)) do deps.outputPrint(line) end
end

function M.runPluginCommand(argsText, deps)
  local profile = deps.profile or arkProfile
  local locale = profile.locale or 'pl'
  local state = deps.state
  local trimmed = trim(argsText)
  local tokens = {}
  for tok in trimmed:gmatch('%S+') do tokens[#tokens + 1] = tok end
  local sub = tokens[1] or ''
  local tr = function(key, params) return messagesMod.translate(key, params or {}, locale) or '' end

  local function sliceFrom(arr, idx)
    local out = {}
    for i = idx, #arr do out[#out + 1] = arr[i] end
    return out
  end

  if sub ~= '' and coreCmd.matchCommand('pass', sub) then
    local restTokens = sliceFrom(tokens, 2)
    if #restTokens == 1 and coreCmd.matchCommand('passReset', restTokens[1]) then
      state.resetPassphrase()
      deps.outputPrint(tr('pass.reset'))
      return
    end
    local value = table.concat(restTokens, ' ')
    if value == '' then
      deps.outputPrint(USAGE_PASS)
      return
    end
    if state.isDerivingKey() and state.getPassphrase() == value then
      deps.outputPrint(tr('pass.deriving'))
      return
    end
    local doneCalled = false
    local okSet = state.setPassphrase(value, function(ok)
      doneCalled = true
      if ok then
        deps.outputPrint(tr('pass.set'))
      else
        deps.outputPrint(tr('pass.deriveFailed'))
      end
    end)
    if not okSet then return end
    if not doneCalled then deps.outputPrint(tr('pass.deriving')) end
    return
  end

  if sub ~= '' and coreCmd.matchCommand('dialect', sub) then
    local arg = (tokens[2] or ''):lower()
    if arg == '' or arg == 'auto' then
      deps.onDialectAuto()
      return
    end
    local r = state.setDialectManual(arg)
    if r and r.ok then
      deps.outputPrint(tr('dialect.set', { dialect = state.getDialectName() }))
      return
    end
    if r and r.reason == 'save' then
      deps.outputPrint(tr('error.saveFailed', {}))
      return
    end
    local valid = deps.validDialectsText or DEFAULT_VALID_DIALECTS
    deps.outputPrint(tr('error.unknownDialect', { valid = valid }))
    return
  end

  if sub ~= '' and coreCmd.matchCommand('colors', sub) then
    local action = coreCmd.parseColorsArgs(sliceFrom(tokens, 2))
    if action.action == 'list' then
      local cols = state.getColors()
      deps.outputPrint(tr('colors.list', { open = cols.open, keyed = cols.keyed }))
      if deps.openColors then deps.openColors() end
      return
    end
    if action.action == 'picker' then
      if deps.openColors then deps.openColors(action.scope) end
      return
    end
    if action.action == 'set' then
      local okC, whyC = state.setColor(action.scope, action.hex)
      if okC then
        if deps.colorsChanged then deps.colorsChanged() end
        deps.outputPrint(tr('colors.set', { which = action.scope, color = action.hex }))
      elseif whyC == 'save' then
        deps.outputPrint(tr('error.saveFailed', {}))
      else
        deps.outputPrint(tr('error.badColorHex', { color = action.hex }))
      end
      return
    end
    if action.action == 'reset' then
      if state.resetColors() ~= false then
        if deps.colorsChanged then deps.colorsChanged() end
        deps.outputPrint(tr('colors.reset'))
      else
        deps.outputPrint(tr('error.saveFailed', {}))
      end
      return
    end
    local validColors = deps.validColorScopesText or DEFAULT_VALID_COLOR_SCOPES
    if action.code == 'BAD_COLOR_HEX' then
      deps.outputPrint(tr('error.badColorHex', { color = action.color or '' }))
    else
      deps.outputPrint(tr('error.unknownColorName', { which = action.token or '', valid = validColors }))
    end
    return
  end

  if sub ~= '' and coreCmd.matchCommand('width', sub) then
    local action = coreCmd.parseWidthArgs(sliceFrom(tokens, 2))
    if action.action == 'error' then
      printText(deps, widthMod.buildWidthHelpBlock(profile, locale))
      return
    end
    deps.widthCommand(action.action)
    return
  end

  if sub ~= '' and coreCmd.matchCommand('echo', sub) then
    local action = coreCmd.parseEchoArgs(sliceFrom(tokens, 2))
    if action.action == 'error' then
      deps.outputPrint(tr('error.unknownEchoArg', { token = action.token }))
      return
    end
    if action.action == 'set' then
      local _, savedEcho = state.setEcho(action.enabled)
      if not savedEcho then
        deps.outputPrint(tr('error.saveFailed', {}))
        return
      end
    end
    deps.outputPrint(tr('echo.status', { state = state.getEcho() and 'on' or 'off' }))
    return
  end

  if sub ~= '' and coreCmd.matchCommand('status', sub) then
    local cols = state.getColors()
    local dialectLabel = deps.getDialectStatusLabel and deps.getDialectStatusLabel() or state.getDialectName()
    deps.outputPrint(tr('status.line', {
      passState = state.getPassStateLabel(),
      dialect = dialectLabel,
      open = cols.open,
      keyed = cols.keyed,
    }))
    if profile.widthControl then deps.widthCommand('status') end
    deps.outputPrint(tr('echo.status', { state = state.getEcho() and 'on' or 'off' }))
    return
  end

  if sub ~= '' and coreCmd.matchCommand('help', sub) then
    printText(deps, widthMod.buildHelp(profile, locale) .. '\n' .. tr('help.mudletExtra'))
    return
  end

  deps.outputPrint(tr('help.short'))
end

function M.createArkSylabCommandHandler(deps)
  return function(command)
    if type(command) ~= 'string' then return false end
    local rest = command:match('^%s*/[Aa][Rr][Kk][Ss][Yy][Ll][Aa][Bb](.*)$')
    if rest == nil then return false end
    if rest ~= '' and not rest:match('^%s') then return false end
    local ok = pcall(function() M.runPluginCommand(trim(rest), deps) end)
    if not ok then
      pcall(function() deps.outputPrint('Blad komendy ArkSylab.') end)
    end
    return true
  end
end

return M
