-- Automatic dialect controller from character race (port of www dialectAuto.js).
-- Pure logic: GMCP requests, timer clock, mirror and output are all injected dependencies.

local messagesMod = require('arksylab.messages')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

function M.createDialectAutoController(deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local clock = assert(deps.clock, 'clock with setTimeout/clearTimeout required')
  local timeoutMs = deps.timeoutMs or 3000
  local state = assert(deps.state, 'state required')
  local getMirrorRace = deps.getMirrorRace or function() return nil end

  local timer = nil
  local started = false
  local destroyed = false
  local unsubscribe = nil

  local function clearTimer()
    if timer ~= nil then
      clock.clearTimeout(timer)
      timer = nil
    end
  end

  local function safeMirrorRace()
    local ok, r = pcall(getMirrorRace)
    if ok then return r end
    return nil
  end

  local function isKnownRace(race)
    return type(race) == 'string' and profile.raceToDialectKey[race] ~= nil
  end

  local function printSetDialect(dialectName)
    if destroyed then return end
    local msg = messagesMod.translate('dialect.set', { dialect = dialectName }, profile.locale)
    if msg then deps.outputPrint(msg) end
  end

  local function warnFallback()
    if destroyed then return end
    local fbName = profile.dialectNames[profile.fallbackDialectKey] or 'czlowiek'
    local msg = messagesMod.translate('dialect.fallback', { dialect = fbName }, profile.locale)
    if msg then deps.outputPrint(msg) end
  end

  local function applyFallback()
    state.setDialectRace(nil)
    warnFallback()
  end

  local function onCharInfo(payload)
    if destroyed then return end
    if state.getDialectMode() ~= 'auto' then return end
    local race = (type(payload) == 'table') and payload.race or nil
    if isKnownRace(race) then
      local hadTimer = (timer ~= nil)
      local prevId = state.getDialectId()
      local resolved = state.setDialectRace(race)
      clearTimer()
      if hadTimer or resolved.dialectId ~= prevId then
        printSetDialect(resolved.dialectName)
      end
      return
    end
    if timer ~= nil then
      clearTimer()
      applyFallback()
    end
  end

  local function beginRequest()
    clearTimer()
    if destroyed then return end
    if not profile.charInfoSource or profile.charInfoSource.type ~= 'gmcp' then
      applyFallback()
      return
    end
    pcall(function() deps.requestGmcp(profile.charInfoSource.request or 'char.info') end)
    timer = clock.setTimeout(function()
      timer = nil
      if destroyed or state.getDialectMode() ~= 'auto' then return end
      applyFallback()
    end, timeoutMs)
  end

  local ctrl = {}
  function ctrl.start()
    if started or destroyed then return end
    started = true
    if type(deps.subscribeGmcpInfo) == 'function' then
      local u = deps.subscribeGmcpInfo(onCharInfo)
      if type(u) == 'function' then unsubscribe = u end
    end
    if state.getDialectMode() ~= 'auto' then
      printSetDialect(state.getDialectName())
      return
    end
    local mr = safeMirrorRace()
    if isKnownRace(mr) then
      local resolved = state.setDialectRace(mr)
      printSetDialect(resolved.dialectName)
      return
    end
    beginRequest()
  end

  function ctrl.requestAuto()
    local info = state.setDialectModeAuto()
    if destroyed then return info end
    local mr = safeMirrorRace()
    if isKnownRace(mr) then
      clearTimer()
      local resolved = state.setDialectRace(mr)
      printSetDialect(resolved.dialectName)
      return { dialectId = resolved.dialectId, dialectName = resolved.dialectName }
    end
    beginRequest()
    return { dialectId = info.dialectId, dialectName = info.dialectName }
  end

  function ctrl.cancelPending() clearTimer() end

  function ctrl.destroy()
    if destroyed then return end
    destroyed = true
    clearTimer()
    if unsubscribe then pcall(unsubscribe); unsubscribe = nil end
  end

  ctrl.onCharInfo = onCharInfo
  return ctrl
end

return M
