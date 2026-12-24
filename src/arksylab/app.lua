-- Top-level ArkSylab Mudlet plugin lifecycle: runtime, GMCP events, triggers, aliases, UI and updater.
-- All game output stays passive except /arksylab commands and local as/ash aliases; odmien lines are
-- never gagged; speech lines are replaced in place on the current buffer line (no deleteLine).

local runtimeMod = require('arksylab.adapter.runtime')
local transportMod = require('arksylab.transport')
local popupMod = require('arksylab.adapter.colorsPopup')
local updaterMod = require('arksylab.updater')
local mudletIo = require('arksylab.mudletIo')
local nativeLoader = require('arksylab.native_loader')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

local PACKAGE_NAME = 'arkadia_mudlet_arksylab'

local function defaultMudletClock(env)
  return {
    setTimeout = function(fn, ms) return env.tempTimer(math.max(0, ms) / 1000, fn) end,
    clearTimeout = function(id) if type(env.killTimer) == 'function' then pcall(env.killTimer, id) end end,
  }
end

local function resolveNative(env, opts, home)
  if opts.native == false then return nil end
  if type(opts.native) == 'table' then return opts.native end
  local dirs = {}
  if type(opts.nativeBaseDir) == 'string' and opts.nativeBaseDir ~= '' then dirs[#dirs + 1] = opts.nativeBaseDir end
  dirs[#dirs + 1] = home .. '/' .. PACKAGE_NAME .. '/native'
  dirs[#dirs + 1] = home .. '/native'
  for _, dir in ipairs(dirs) do
    local ok, m = pcall(nativeLoader.load, { baseDir = dir })
    if ok and type(m) == 'table' then return m end
  end
  return nil
end

function M.new(env, opts)
  env = env or _G
  opts = opts or {}
  local profile = opts.profile or arkProfile

  local function homeDir()
    if type(env.getMudletHomeDir) == 'function' then return tostring(env.getMudletHomeDir()) end
    return '.'
  end

  local nativeMod = resolveNative(env, opts, homeDir())

  local function printLine(text)
    local echoFn = (type(env.echo) == 'function') and env.echo or nil
    return mudletIo.printLine(text, echoFn)
  end

  local function sendQuiet(cmd)
    if type(env.send) ~= 'function' then return false end
    local ok, r = pcall(env.send, cmd, false)
    return ok and r ~= false
  end

  local function requestGmcp(pkg)
    if type(env.sendGMCP) ~= 'function' or type(pkg) ~= 'string' then return false end
    local ok, r = pcall(env.sendGMCP, pkg:lower())
    return ok and r ~= false
  end

  local function enableObjectsModule()
    if type(env.sendGMCP) ~= 'function' then return false end
    local ok, r = pcall(env.sendGMCP, 'Core.Supports.Add', '["Objects"]')
    return ok and r ~= false
  end

  local function rawGmcp()
    local g = rawget(env, 'gmcp')
    if type(g) == 'table' then return g end
    return {}
  end

  local function gmcpField(section, key)
    local g = rawGmcp()
    local s = type(g[section]) == 'table' and g[section] or nil
    if not s then return nil end
    return s[key]
  end

  local colorsPopupRef = nil
  local rt = runtimeMod.createRuntime({
    profile = profile,
    storeDir = homeDir(),
    storeNative = nativeMod,
    clock = opts.clock or defaultMudletClock(env),
    sendQuiet = sendQuiet,
    requestGmcp = requestGmcp,
    outputPrint = printLine,
    openColors = function(scope) if colorsPopupRef then return colorsPopupRef.open(scope) end return false end,
    colorsChanged = function() if colorsPopupRef and colorsPopupRef.isOpen() then colorsPopupRef.refresh() end end,
    getMirrorRace = function() local ci = gmcpField('char', 'info'); return type(ci) == 'table' and ci.race or nil end,
    initialCharId = (function() local ci = gmcpField('char', 'info'); return type(ci) == 'table' and ci.id or nil end)(),
    native = nativeMod,
    kdfOpts = {
      native = nativeMod,
      timers = {
        set = function(sec, fn) return env.tempTimer(sec, fn) end,
        kill = function(id) if type(env.killTimer) == 'function' then pcall(env.killTimer, id) end end,
      },
    },
    hasCsprng = opts.hasCsprng,
    rng = opts.rng,
  })

  local bufferDeps = {
    selectSection = type(env.selectSection) == 'function' and function(a, b) return env.selectSection(a, b) end or nil,
    replace = type(env.replace) == 'function' and function(t) return env.replace(t) end or nil,
    setFgColor = type(env.setFgColor) == 'function' and function(r, g, b) return env.setFgColor(r, g, b) end or nil,
    deselect = type(env.deselect) == 'function' and function() return env.deselect() end or nil,
  }

  local destroyed = false
  local started = false
  local api = nil
  local publicTbl = nil

  local stateProxy = {
    getColors = function()
      local st = rt.getState()
      if st then return st.getColors() end
      return { open = profile.defaultColors.open, keyed = profile.defaultColors.keyed }
    end,
    setColor = function(scope, hex)
      local st = rt.getState()
      if st then return st.setColor(scope, hex) end
      return false
    end,
  }

  local colorsPopup = popupMod.createColorsPopup({
    state = stateProxy,
    getGeyser = function() return type(env.Geyser) == 'table' and env.Geyser or rawget(_G, 'Geyser') end,
    outputPrint = printLine,
  })
  colorsPopupRef = colorsPopup

  local versionStr = opts.version
  if type(versionStr) ~= 'string' then
    local okV, vMod = pcall(require, 'arksylab.version')
    versionStr = (okV and type(vMod) == 'string') and vMod or '1.0.0'
  end

  local upDeps = {
    getHomeDir = homeDir,
    currentVersion = versionStr,
    downloadFile = function(path, url)
      if type(env.downloadFile) ~= 'function' then return false end
      return env.downloadFile(path, url)
    end,
    registerHandler = function(ev, fn)
      if type(env.registerAnonymousEventHandler) ~= 'function' then return nil end
      return env.registerAnonymousEventHandler(ev, fn)
    end,
    killHandler = function(id)
      if type(env.killAnonymousEventHandler) ~= 'function' then return false end
      return env.killAnonymousEventHandler(id)
    end,
    uninstallPackage = function(name)
      if type(env.uninstallPackage) == 'function' then return env.uninstallPackage(name) end
      return nil
    end,
    installPackage = function(path)
      if type(env.installPackage) == 'function' then return env.installPackage(path) end
      return nil
    end,
    tempTimer = function(sec, fn)
      if type(env.tempTimer) == 'function' then return env.tempTimer(sec, fn) end
      return nil
    end,
    removeFile = function(p) return os.remove(p) end,
    outputPrint = printLine,
  }
  if type(env.mudletOlderThan) == 'function' then upDeps.mudletOlderThan = function(a, b) return env.mudletOlderThan(a, b) end end
  for k, v in pairs(opts.updaterDeps or {}) do upDeps[k] = v end
  local updater = updaterMod.new(upDeps)

  local eventIds = {}
  local updaterStartTimer = nil
  local startupDelaySec = opts.startupUpdateDelaySec or 10

  local function registerEvent(evName, fn)
    if type(env.registerAnonymousEventHandler) ~= 'function' then return end
    local ok, id = pcall(env.registerAnonymousEventHandler, evName, fn)
    if ok and id ~= nil then eventIds[#eventIds + 1] = id end
  end

  local function refreshPopupIfOpen()
    if colorsPopup.isOpen() then colorsPopup.refresh() end
  end

  local function handleCharInfoPayload(p)
    if destroyed or type(p) ~= 'table' then return end
    rt.handleCharInfo(p)
    refreshPopupIfOpen()
  end

  api = {}

  function api.isStarted() return started end
  function api.isDestroyed() return destroyed end
  function api.getRuntime() return rt end
  function api.getCharacterId() return rt.getCharacterId() end

  function api.start()
    if destroyed then return false end
    if started then return true end
    -- Replace any previous live instance registered on the same environment
    local prev = rawget(env, 'arksylab')
    if type(prev) == 'table' and type(prev.app) == 'table' and type(prev.app.destroy) == 'function'
        and prev.app ~= api then
      pcall(function() prev.app.destroy() end)
    end
    started = true

    publicTbl = {
      app = api,
      onLine = function(l) return api.onLine(l) end,
      onCommandInput = function() local c = rawget(env, 'command'); return api.handleCommandInput(c) end,
      onAsAshInput = function() local c = rawget(env, 'command'); return api.handleAsAshInput(c) end,
    }
    rawset(env, 'arksylab', publicTbl)

    transportMod.init(env)

    registerEvent('gmcp.char.info', function()
      if destroyed then return end
      handleCharInfoPayload(gmcpField('char', 'info'))
    end)
    registerEvent('gmcp.char.options', function(ev, fullKey)
      if destroyed then return end
      if fullKey ~= 'gmcp.char.options' then return end
      local p = gmcpField('char', 'options')
      if type(p) == 'table' then rt.handleGmcpOptionsPackage('char.options', p) end
    end)
    registerEvent('gmcp.objects.nums', function()
      if destroyed then return end
      local p = gmcpField('objects', 'nums')
      if type(p) == 'table' then rt.handleGmcpObjects('objects.nums', p) end
    end)
    registerEvent('gmcp.objects.data', function()
      if destroyed then return end
      local p = gmcpField('objects', 'data')
      if type(p) == 'table' then rt.handleGmcpObjects('objects.data', p) end
    end)
    registerEvent('sysProtocolEnabled', function(_, proto)
      if proto == 'GMCP' then enableObjectsModule() end
    end)
    enableObjectsModule()
    registerEvent('sysUninstallPackage', function(_, name)
      if name == PACKAGE_NAME then api.destroy() end
    end)
    registerEvent('sysExitEvent', function() api.destroy() end)

    -- Seed from current GMCP mirror tables (important when package loads/reloads mid-session).
    local ci = gmcpField('char', 'info')
    if type(ci) == 'table' then handleCharInfoPayload(ci) end
    local onums = gmcpField('objects', 'nums')
    if type(onums) == 'table' then rt.handleGmcpObjects('objects.nums', onums) end
    local odata = gmcpField('objects', 'data')
    if type(odata) == 'table' then rt.handleGmcpObjects('objects.data', odata) end
    local copts = gmcpField('char', 'options')
    if type(copts) == 'table' then rt.handleGmcpOptionsPackage('char.options', copts) end

    if type(env.tempTimer) == 'function' and startupDelaySec and startupDelaySec >= 0 then
      updaterStartTimer = env.tempTimer(startupDelaySec, function()
        updaterStartTimer = nil
        if not destroyed then pcall(function() updater.check(false) end) end
      end)
    end
    return true
  end

  function api.onLine(lineText)
    if destroyed then return end
    local text = lineText
    if type(text) ~= 'string' then
      local lg = rawget(env, 'line')
      if type(lg) == 'string' then text = lg elseif type(env.getCurrentLine) == 'function' then text = env.getCurrentLine() end
    end
    if type(text) ~= 'string' or text == '' then return end
    pcall(function() rt.handleLine(text) end)
    local ok, dec = pcall(function() return rt.handleSpeechLine(text) end)
    if ok and type(dec) == 'table' and dec.action == 'replace' then
      pcall(function() mudletIo.applySpeechDecision(dec, bufferDeps) end)
    end
  end

  function api.handleAsAshInput(cmdText)
    if destroyed then return false end
    local c = (type(cmdText) == 'string') and cmdText or rawget(env, 'command')
    if type(c) ~= 'string' then return false end
    local ok, r = pcall(function() return rt.handleAsAsh(c) end)
    return ok and r == true
  end

  function api.handleCommandInput(cmdText)
    if destroyed then return false end
    local c = (type(cmdText) == 'string') and cmdText or rawget(env, 'command')
    if type(c) ~= 'string' then return false end
    local rest = c:match('^%s*/[Aa][Rr][Kk][Ss][Yy][Ll][Aa][Bb](.*)$')
    if rest == nil then return false end
    local trimmed = (rest:match('^%s*(.-)%s*$') or ''):lower()
    if trimmed == 'aktualizuj' or trimmed == 'update' then
      pcall(function() updater.check(true) end)
      return true
    end
    if trimmed:match('^aktualizuj%s') or trimmed:match('^update%s') then return false end
    local ok, r = pcall(function() return rt.handlePluginCommand(c) end)
    return ok and r == true
  end

  function api.destroy()
    if destroyed then return end
    destroyed = true
    for _, id in ipairs(eventIds) do
      if type(env.killAnonymousEventHandler) == 'function' then pcall(env.killAnonymousEventHandler, id) end
    end
    eventIds = {}
    if updaterStartTimer ~= nil and type(env.killTimer) == 'function' then
      pcall(env.killTimer, updaterStartTimer)
      updaterStartTimer = nil
    end
    pcall(function() updater.destroy() end)
    pcall(function() colorsPopup.destroy() end)
    pcall(function() rt.destroy() end)
    pcall(function() transportMod.teardown(env) end)
    if rawget(env, 'arksylab') == publicTbl then rawset(env, 'arksylab', nil) end
  end

  return api
end

function M.startDefault(env)
  local e = env or _G
  local prev = rawget(e, 'arksylab')
  if type(prev) == 'table' and type(prev.app) == 'table' and type(prev.app.destroy) == 'function' then
    pcall(function() prev.app.destroy() end)
  end
  local a = M.new(e)
  a.start()
  return a
end

return M
