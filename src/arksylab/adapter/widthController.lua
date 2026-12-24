-- Screen-width controller composing pure width reducer with store, GMCP, timers and output.
-- Port of www widthController.js adapted to Lua 5.1 colon store and dot clock API.
-- Only exact profile.widthControl.gmcpPackage (case-insensitive) is accepted as width data;
-- Char.Options.Info / char.options.info and other packages are rejected.

local widthCore = require('arksylab.width')
local stateMod = require('arksylab.adapter.state')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

local DEFAULT_READ_TIMEOUT_MS = 2000
local DEFAULT_SET_TIMEOUT_MS = 2000

local function defaultClock()
  return {
    setTimeout = function(fn, ms) return tempTimer(ms / 1000, fn) end,
    clearTimeout = function(id) return killTimer(id) end,
  }
end

function M.createWidthController(deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local clock = deps.clock or defaultClock()
  local readMs = deps.readTimeoutMs or DEFAULT_READ_TIMEOUT_MS
  local setMs = deps.setTimeoutMs or DEFAULT_SET_TIMEOUT_MS
  local store = assert(deps.store, 'store required')
  local widthKey = stateMod.STORAGE_KEYS.width or 'width'
  local gmcpPackage = (profile.widthControl and profile.widthControl.gmcpPackage) or 'char.options'
  local defaultRequest = (profile.widthControl and profile.widthControl.request) or 'char.options'

  local stored = store:get(widthKey)
  local state = widthCore.createWidthState(profile, (type(stored) == 'table' and stored) or {})
  local readTimer = nil
  local setTimer = nil
  local started = false
  local destroyed = false
  local unsubscribe = nil
  local mergedOptions = {}
  local ctrl = nil

  local function clearTimers()
    if readTimer ~= nil then
      clock.clearTimeout(readTimer)
      readTimer = nil
    end
    if setTimer ~= nil then
      clock.clearTimeout(setTimer)
      setTimer = nil
    end
  end

  local applyEvent

  local function syncTimers()
    if state.pendingRead then
      if readTimer == nil then
        readTimer = clock.setTimeout(function()
          readTimer = nil
          if not destroyed and state.pendingRead then applyEvent({ type = 'read-timeout' }) end
        end, readMs)
      end
    elseif readTimer ~= nil then
      clock.clearTimeout(readTimer)
      readTimer = nil
    end

    if state.pendingInternal ~= nil then
      if setTimer == nil then
        setTimer = clock.setTimeout(function()
          setTimer = nil
          if not destroyed and state.pendingInternal ~= nil then applyEvent({ type = 'set-timeout' }) end
        end, setMs)
      end
    elseif setTimer ~= nil then
      clock.clearTimeout(setTimer)
      setTimer = nil
    end
  end

  local function executeEffect(effect)
    local t = effect.type
    if t == 'persist' then
      pcall(function()
        store:set(widthKey, { mode = effect.mode or 'auto', originalWidth = effect.originalWidth })
      end)
      return
    end
    if t == 'send-command' then
      if type(effect.command) == 'string' and effect.command ~= '' and type(deps.sendQuiet) == 'function' then
        pcall(deps.sendQuiet, effect.command)
      end
      return
    end
    if t == 'gmcp-request' then
      if type(deps.requestGmcp) == 'function' then
        local pkg = effect.package or defaultRequest
        pcall(deps.requestGmcp, pkg)
      end
      return
    end
    if t == 'notify' then
      local okR, text = pcall(widthCore.renderWidthNotice, effect)
      if okR and type(text) == 'string' and text ~= '' and type(deps.outputPrint) == 'function' then
        for line in (text .. '\n'):gmatch('(.-)\n') do
          pcall(deps.outputPrint, line)
        end
      end
    end
  end

  applyEvent = function(event)
    if destroyed then return end
    local out = widthCore.reduceWidth(state, event)
    state = out.state
    for _, effect in ipairs(out.effects) do executeEffect(effect) end
    syncTimers()
  end

  local function handleGmcpPackage(packageName, payload)
    if destroyed then return false end
    if type(packageName) ~= 'string' or packageName:lower() ~= gmcpPackage:lower() then return false end
    if type(payload) == 'table' and #payload == 0 then
      for k, v in pairs(payload) do mergedOptions[k] = v end
    end
    applyEvent({ type = 'gmcp', package = gmcpPackage, payload = payload })
    return true
  end

  local function onGmcpOptions(a, b)
    if destroyed then return end
    if b ~= nil and type(a) == 'string' then
      handleGmcpPackage(a, b)
    else
      handleGmcpPackage(gmcpPackage, a)
    end
  end

  ctrl = {}
  local function clearMergedOptions()
    for k in pairs(mergedOptions) do mergedOptions[k] = nil end
  end

  function ctrl.start()
    if started or destroyed then return end
    clearMergedOptions()
    started = true
    if type(deps.subscribeGmcpOptions) == 'function' then
      local okS, u = pcall(deps.subscribeGmcpOptions, onGmcpOptions)
      if okS and type(u) == 'function' then unsubscribe = u end
    end
    applyEvent({ type = 'start' })
  end

  function ctrl.command(action)
    if destroyed then return end
    applyEvent({ type = 'command', action = action })
  end

  function ctrl.getState()
    return state
  end

  function ctrl.getMergedOptions()
    local out = {}
    for k, v in pairs(mergedOptions) do out[k] = v end
    return out
  end

  ctrl.handleGmcpPackage = handleGmcpPackage

  function ctrl.destroy()
    if destroyed then return end
    clearMergedOptions()
    destroyed = true
    clearTimers()
    if unsubscribe then
      pcall(unsubscribe)
      unsubscribe = nil
    end
  end

  return ctrl
end

return M
