-- Per-character runtime composition: session store, keyring/KDF, controllers and handlers.
-- Pure logic with injected dependencies: zero Mudlet UI calls, zero game polling loops,
-- zero global event registration (the Etap 3 binding layer wires triggers/events here).

local storeMod = require('arksylab.store')
local kdfMod = require('arksylab.kdf')
local stateMod = require('arksylab.adapter.state')
local dialectAutoMod = require('arksylab.adapter.dialectAuto')
local widthCtrlMod = require('arksylab.adapter.widthController')
local odmianaMod = require('arksylab.adapter.odmiana')
local objectsMod = require('arksylab.adapter.objects')
local sendMod = require('arksylab.adapter.send')
local receiveMod = require('arksylab.adapter.receive')
local commandsMod = require('arksylab.adapter.commands')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

local function defaultClock()
  return {
    setTimeout = function(fn, ms) return tempTimer(ms / 1000, fn) end,
    clearTimeout = function(id) return killTimer(id) end,
  }
end

local function isValidCharId(v)
  return type(v) == 'number' and v > 0 and v % 1 == 0 and v < 9007199254740992
end

function M.createRuntime(deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local clock = deps.clock or defaultClock()

  local function safeSendQuiet(cmd)
    if type(deps.sendQuiet) == 'function' then return deps.sendQuiet(cmd) end
    return false
  end
  local function safeRequestGmcp(pkg)
    if type(deps.requestGmcp) == 'function' then return deps.requestGmcp(pkg) end
    return false
  end
  local function safeOutputPrint(line)
    if type(deps.outputPrint) == 'function' then deps.outputPrint(line) end
  end

  local baseKdfOpts = {}
  for k, v in pairs(deps.kdfOpts or {}) do baseKdfOpts[k] = v end
  if baseKdfOpts.native == nil and deps.native ~= nil then baseKdfOpts.native = deps.native end
  if baseKdfOpts.timers == nil and deps.kdfTimers ~= nil then baseKdfOpts.timers = deps.kdfTimers end

  local hasCsprngFn = nil
  if type(deps.hasCsprng) == 'function' then hasCsprngFn = deps.hasCsprng end

  local currentSession = nil
  local currentCharId = nil
  local destroyed = false

  local function storeFor(charId, memoryOnly)
    if memoryOnly then
      if type(deps.openMemoryStore) == 'function' then return deps.openMemoryStore() end
      return storeMod.openMemory()
    end
    if type(deps.makeStoreForChar) == 'function' then
      local s = deps.makeStoreForChar(charId)
      assert(type(s) == 'table', 'makeStoreForChar must return a store table')
      return s
    end
    assert(type(deps.storeDir) == 'string' and deps.storeDir ~= '', 'storeDir required when makeStoreForChar is not provided')
    return storeMod.forCharacter({ dir = deps.storeDir, native = deps.storeNative }, charId)
  end

  local function destroySession(s)
    if not s or not s.alive then return end
    s.alive = false
    pcall(function() s.widthCtrl.destroy() end)
    pcall(function() s.dialectAuto.destroy() end)
    pcall(function() s.state.dispose() end)
    pcall(function() s.odmianaReader.destroy() end)
    pcall(function() s.objectsStore.clear() end)
    if s.ownsKdf and s.sessionKdf then
      pcall(function() s.sessionKdf:teardown() end)
    end
  end

  local function buildSession(charId, memoryOnly)
    local store = storeFor(charId, memoryOnly)
    local sessionKdf = deps.kdf or kdfMod.new(baseKdfOpts)
    local ownsKdf = deps.kdf == nil
    local state = stateMod.createCharacterState({
      store = store, kdf = sessionKdf, profile = profile, tables = deps.tables,
    })
    local odmianaCache = odmianaMod.createOdmianaCache(100)
    local odmianaReader = odmianaMod.createOdmianaReader({ cache = odmianaCache })
    local objectsStore = objectsMod.createObjectsStore()

    local widthCtrl = widthCtrlMod.createWidthController({
      store = store,
      clock = clock,
      profile = profile,
      sendQuiet = safeSendQuiet,
      requestGmcp = safeRequestGmcp,
      outputPrint = safeOutputPrint,
      readTimeoutMs = deps.widthReadTimeoutMs,
      setTimeoutMs = deps.widthSetTimeoutMs,
    })

    local dialectAuto = dialectAutoMod.createDialectAutoController({
      state = state,
      clock = clock,
      profile = profile,
      timeoutMs = deps.dialectTimeoutMs,
      getMirrorRace = deps.getMirrorRace,
      requestGmcp = safeRequestGmcp,
      outputPrint = safeOutputPrint,
    })

    local csprngCheck = hasCsprngFn or function() return sessionKdf:hasCsprng() end
    local rngFn = deps.rng or function(n) return sessionKdf:randomBytes(n) end

    local asAshHandler = sendMod.createAsAshHandler({
      profile = profile,
      codec = deps.codec,
      sendQuiet = safeSendQuiet,
      outputPrint = safeOutputPrint,
      getObjects = function() return objectsStore.list() end,
      getOdmianaForms = function(desc) return odmianaReader.getOdmianaForms(desc) end,
      hasPassphrase = function() return state.hasPassphrase() end,
      isDerivingKey = function() return state.isDerivingKey() end,
      getKey = function() return state.getKey() end,
      getDialectId = function() return state.getDialectId() end,
      hasCsprng = csprngCheck,
      rng = rngFn,
    })

    local cmdHandler = commandsMod.createArkSylabCommandHandler({
      profile = profile,
      outputPrint = safeOutputPrint,
      state = commandsMod.createCommandState(state, dialectAuto),
      openColors = deps.openColors,
      colorsChanged = deps.colorsChanged,
      onDialectAuto = function() return dialectAuto.requestAuto() end,
      widthCommand = function(action) widthCtrl.command(action) end,
      getDialectStatusLabel = function() return commandsMod.formatDialectStatusLabel(state) end,
    })

    local s = {
      alive = true,
      memoryOnly = memoryOnly,
      store = store,
      sessionKdf = sessionKdf,
      ownsKdf = ownsKdf,
      state = state,
      widthCtrl = widthCtrl,
      dialectAuto = dialectAuto,
      odmianaReader = odmianaReader,
      objectsStore = objectsStore,
      asAshHandler = asAshHandler,
      cmdHandler = cmdHandler,
    }

    widthCtrl.start()
    dialectAuto.start()
    return s
  end

  local function switchTo(charId, memoryOnly)
    destroySession(currentSession)
    currentCharId = (memoryOnly and nil) or charId
    currentSession = buildSession(currentCharId, memoryOnly)
  end

  if isValidCharId(deps.initialCharId) then
    switchTo(deps.initialCharId, false)
  else
    switchTo(nil, true)
  end

  local rt = {}

  function rt.handleCharInfo(payload)
    if destroyed or type(payload) ~= 'table' then return false end
    local rawId = payload.id
    if isValidCharId(rawId) and rawId ~= currentCharId then
      switchTo(rawId, false)
    end
    local s = currentSession
    if s and s.alive then s.dialectAuto.onCharInfo(payload) end
    return true
  end

  function rt.handleCharInfoPackage(packageName, payload)
    if type(packageName) ~= 'string' or packageName:lower() ~= 'char.info' then return false end
    return rt.handleCharInfo(payload)
  end

  function rt.handleGmcpOptionsPackage(packageName, payload)
    if destroyed or not currentSession then return false end
    return currentSession.widthCtrl.handleGmcpPackage(packageName, payload)
  end

  function rt.handleGmcpObjects(packageName, payload)
    if destroyed or not currentSession then return false end
    return currentSession.objectsStore.handleGmcp(packageName, payload)
  end

  function rt.handleGmcp(packageName, payload)
    if destroyed or type(packageName) ~= 'string' then return false end
    local low = packageName:lower()
    if low == 'char.info' then return rt.handleCharInfoPackage(packageName, payload) end
    if low == 'char.options' then return rt.handleGmcpOptionsPackage(packageName, payload) end
    if low == 'objects.nums' or low == 'objects.data' then return rt.handleGmcpObjects(packageName, payload) end
    return false
  end

  function rt.handleLine(line)
    if destroyed or not currentSession then return nil end
    currentSession.odmianaReader.handleLine(line)
    return nil
  end

  function rt.handleAsAsh(command)
    if destroyed or not currentSession then return false end
    return currentSession.asAshHandler(command)
  end

  function rt.handlePluginCommand(command)
    if destroyed or not currentSession then return false end
    return currentSession.cmdHandler(command)
  end

  function rt.handleSpeechLine(line)
    if destroyed or not currentSession then return { action = 'pass' } end
    local s = currentSession
    return receiveMod.decideSpeechLine(line, {
      profile = profile,
      codec = deps.codec,
      getKey = function() return s.state.getKey() end,
      getDialectId = function() return s.state.getDialectId() end,
      getColors = function() return s.state.getColors() end,
      getEcho = function() return s.state.getEcho() end,
    })
  end

  function rt.handleWidthCommand(action)
    if destroyed or not currentSession then return end
    currentSession.widthCtrl.command(action)
  end

  function rt.getCharacterId() return currentCharId end

  function rt.isMemoryOnly()
    if currentSession then return currentSession.memoryOnly == true end
    return true
  end

  function rt.getState()
    if currentSession then return currentSession.state end
    return nil
  end

  function rt.getObjectsCount()
    if not currentSession then return 0 end
    return currentSession.objectsStore.count()
  end

  function rt.getOdmianaForms(desc)
    if not currentSession then return nil end
    return currentSession.odmianaReader.getOdmianaForms(desc)
  end

  function rt.destroy()
    if destroyed then return end
    destroyed = true
    destroySession(currentSession)
    currentSession = nil
  end

  return rt
end

return M
