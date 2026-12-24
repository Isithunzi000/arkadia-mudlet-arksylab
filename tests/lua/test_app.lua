local appMod = require("arksylab.app")
local trMod = require("arksylab.transport")
local syllMod = require("arksylab.syllables")
local idx = require("arksylab.index")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local codec = idx.createCodec({ tables = syllMod.loadDefaultDialects(), profile = ark })

local function countNonGroupTriggers(stub)
  local n = 0
  for _, item in pairs(stub.state.items) do
    if item.kind == 'trigger' and not item.isGroup then n = n + 1 end
  end
  return n
end

local function makeTempHome()
  local native = h.nativeModule()
  local base = (os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"):gsub("\\", "/"):gsub("/+$", "")
  local d = base .. "/arksylab_app_home_" .. tostring(os.time())
  local ok = native.mkdir(d)
  if not ok then
    d = base .. "/arksylab_app_home_" .. tostring(os.time()) .. "_" .. tostring(math.floor(os.clock() * 1000000))
    native.mkdir(d)
  end
  return d
end

local function makeAppEnv(stub, over)
  over = over or {}
  local home = over.home or makeTempHome()
  local native = h.nativeModule()
  local scryptCalls = 0
  local countingNative = {}
  for k, v in pairs(native) do countingNative[k] = v end
  countingNative.scrypt = function(...) scryptCalls = scryptCalls + 1 return native.scrypt(...) end
  stub.setHome(home)
  local upDownloads = {}
  local deps = {
    native = countingNative,
    clock = h.makeClock(),
    version = '1.0.0',
    updaterDeps = {
      downloadFile = function(path, url) upDownloads[#upDownloads + 1] = { path = path, url = url } return true end,
      registerHandler = function(ev, fn) return registerAnonymousEventHandler(ev, fn) end,
      killHandler = function(id) return killAnonymousEventHandler(id) end,
      tempTimer = function(sec, fn) return tempTimer(sec, fn) end,
      removeFile = function(p) return os.remove(p) end,
      getHomeDir = function() return home end,
    },
  }
  for k, v in pairs(over.deps or {}) do deps[k] = v end
  local app = appMod.new(_G, deps)
  local info = { home = home, app = app, deps = deps, upDownloads = upDownloads }
  function info.scryptCalls() return scryptCalls end
  function info.charFile(charId) return home .. "/arksylab_char_" .. tostring(charId) .. ".lua" end
  return info
end

local function runItemCode(item, envOverrides)
  local chunk = assert(loadstring(item.code))
  local savedCommand = rawget(_G, 'command')
  if envOverrides and envOverrides.command ~= nil then rawset(_G, 'command', envOverrides.command) end
  local env = setmetatable(envOverrides or {}, { __index = _G })
  setfenv(chunk, env)
  local ok, err = pcall(chunk)
  rawset(_G, 'command', savedCommand)
  if not ok then error(err, 2) end
end

local function cleanupHomeFiles(home)
  -- remove char store files created in known test ids and temp files, then dir
  for _, id in ipairs({ 6001, 6002, 7001, 7002, 8001, 8002, 9001, 9002, 9101, 9102 }) do
    pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua")
    pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua.tmp")
  end
  for _, f in ipairs({ "arkadia_mudlet_arksylab_update_cache.lua", "arkadia_mudlet_arksylab_update_meta.json", "arkadia_mudlet_arksylab_update.mpackage" }) do
    pcall(os.remove, home .. "/" .. f)
  end
  pcall(os.remove, home)
end

return {
  { name = "app start is idempotent and destroy cleans every trigger, alias, timer, handler and Geyser label", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    assert(type(app) == 'table', 'app.new must return instance')
    app.start()
    app.start() -- idempotent
    h.eq(countNonGroupTriggers(stub), 1)
    h.eq(stub.itemCount('alias'), 3)
    assert(stub.handlerCount() >= 6)
    h.eq(type(app.getCharacterId) == 'function' and app.getCharacterId() or app.getRuntime().getCharacterId(), nil)

    -- open color popup so Geyser labels exist and verify destroy removes them
    app.handleCommandInput('/arksylab kolory otwarte')
    h.eq(stub.itemCount('alias'), 3)
    assert(app.isStarted() == true)

    app.destroy()
    app.destroy()
    h.eq(stub.itemCount('trigger'), 0)
    h.eq(stub.itemCount('alias'), 0)
    h.eq(stub.handlerCount(), 0)
    h.eq(stub.pendingTimerCount(), 0)
    local labels = 0
    for _ in pairs(stub.state.geyserLabels) do labels = labels + 1 end
    h.eq(labels, 0, 'zero Geyser labels after destroy')
    h.eq(app.isDestroyed(), true)
    cleanupHomeFiles(info.home)
  end },

  { name = "starting a new app instance cleanly replaces previous instance without duplicates", fn = function(stub)
    local info1 = makeAppEnv(stub)
    local app1 = info1.app
    app1.start()
    local hCount = stub.handlerCount()
    local info2 = makeAppEnv(stub, { home = info1.home })
    info2.app.start() -- must auto-destroy previous app on same env
    h.eq(app1.isDestroyed(), true)
    h.eq(countNonGroupTriggers(stub), 1)
    h.eq(stub.itemCount('alias'), 3)
    h.eq(stub.handlerCount(), hCount, 'no duplicated event handlers after restart')
    h.eq(_G.arksylab.app, info2.app)
    info2.app.destroy()
    h.eq(stub.handlerCount(), 0)
    cleanupHomeFiles(info1.home)
  end },

  { name = "line trigger feeds odmien passively and replaces speech in place with zero deleteLine gags", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    app.handleCommandInput('/arksylab echo off')
    app.handleCommandInput('/arksylab haslo tajne haslo testowe')
    local key = app.getRuntime().getState().getKey()
    assert(type(key) == 'string' and #key == 32, 'session key ready via native kdf')

    local enc = codec.encodeForSend('Witaj Alabaster', { mode = 'keyed', dialectId = 0, key = key, rng = h.rngSeq(4242) })
    local line = 'Alabaster mowi: ' .. enc.wire
    stub.setBufferLine(line)
    local lineItem
    for _, item in pairs(stub.state.items) do if item.kind == 'trigger' and not item.isGroup then lineItem = item break end end
    runItemCode(lineItem, { line = line, arksylab = _G.arksylab })
    h.eq(stub.state.bufferLine, 'Alabaster mowi: w ArkSylab dialekt czlowiek (haslo): Witaj Alabaster')
    h.eq(stub.state.deleteLineCount, 0)

    stub.setBufferLine('Szary karczmarz odmienia sie nastepujaco:')
    runItemCode(lineItem, { line = 'Szary karczmarz odmienia sie nastepujaco:', arksylab = _G.arksylab })
    h.eq(stub.state.bufferLine, 'Szary karczmarz odmienia sie nastepujaco:')
    h.eq(stub.state.deleteLineCount, 0)
    app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "echo on keeps raw payload plus decoded text, echo off shows single decoded line", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    local enc = codec.encodeForSend('proba echo', { mode = 'open', dialectId = 0, rng = h.rngSeq(4243) })
    local rawLine = 'Alabaster mowi: ' .. enc.wire
    app.handleCommandInput('/arksylab echo on')
    stub.setBufferLine(rawLine)
    app.onLine(rawLine)
    local out1 = stub.state.bufferLine
    assert(out1:find(enc.wire, 1, true) and out1:find('proba echo', 1, true), 'echo on contains raw wire and decoded text')
    local _, nNl = out1:gsub('\n', '')
    h.eq(nNl, 1)
    app.handleCommandInput('/arksylab echo off')
    stub.setBufferLine(rawLine)
    app.onLine(rawLine)
    assert(not stub.state.bufferLine:find('\n', 1, true))
    assert(not stub.state.bufferLine:find(enc.wire, 1, true), 'echo off replaced raw payload in place')
    app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "as and ash aliases send game command quietly via send(cmd,false) and suppress original typed text", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    rawset(_G, 'gmcp', { char = { info = { id = 6001, race = 'czlowiek' } } })
    stub.fireEvent('gmcp.char.info', 'gmcp.char.info')
    h.eq(app.getRuntime().getCharacterId(), 6001)

    local cmdAlias
    for _, it in pairs(stub.state.items) do
      if it.kind == 'alias' and it.regex:find('/%[Aa%]') then cmdAlias = it end
    end
    -- find aliases by name patterns via transport list
    local asItem, ashItem, pluginItem
    for _, a in ipairs(trMod.ALIASES) do
      local it
      for _, cand in pairs(stub.state.items) do if cand.kind == 'alias' and cand.regex == a.regex then it = cand break end end
      if a.name:find('_ash$') then ashItem = it elseif a.name:find('_as$') then asItem = it else pluginItem = it end
    end
    runItemCode(pluginItem, { command = '/arksylab haslo super sekret', arksylab = _G.arksylab })
    assert(app.getRuntime().getState().hasPassphrase(), 'passphrase set through alias script')

    runItemCode(ashItem, { command = 'ash powiedz Alabaster testujemy', arksylab = _G.arksylab })
    local found = nil
    for _, s in ipairs(stub.state.sends) do
      if s.cmd:sub(1, 8) == 'powiedz ' then found = s end
      assert(not s.cmd:match('^ash '), 'raw ash command never sent to game')
    end
    assert(found ~= nil, 'encoded powiedz command sent')
    h.eq(found.show, false, 'sendQuiet uses send(cmd, false)')
    local wire = found.cmd:sub(9)
    local dec = codec.decodePayload(wire, { defaultDialectId = 0, key = app.getRuntime().getState().getKey() })
    h.eq(dec.text, 'Alabaster testujemy')

    local sendsBefore = #stub.state.sends
    h.eq(app.handleAsAshInput('powiedz zwykla mowa'), false)
    h.eq(#stub.state.sends, sendsBefore)
    h.eq(app.handleCommandInput('/sklep kup cos'), false)
    app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "/arksylab aktualizuj triggers manual updater check and startup timer triggers auto check", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    -- startup auto timer is scheduled via tempTimer on stub (10s) plus controllers use virtual clock (opts.clock)
    local autoFound = false
    for _, dl in ipairs(info.upDownloads) do autoFound = true end
    h.eq(#info.upDownloads, 0, 'no updater download before startup timer fires')
    stub.advanceSec(10)
    h.eq(#info.upDownloads, 1, 'startup timer fires auto check once')
    assert(info.upDownloads[1].url:find('releases/latest/download/latest.json', 1, true))

    h.eq(app.handleCommandInput('/arksylab aktualizuj'), true)
    h.eq(#info.upDownloads, 2, 'manual aktualizuj starts manual check immediately')
    h.eq(app.handleCommandInput('/arksylab aktualizuj teraz extra'), false, 'extra args are not aktualizuj exact command')
    app.destroy()
    h.eq(stub.handlerCount(), 0)
    cleanupHomeFiles(info.home)
  end },

  { name = "GMCP events feed width controller and objects; partial options and object list drive send", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    rawset(_G, 'gmcp', {
      char = { info = { id = 8001, race = 'elf' }, options = { screen_width = 80 } },
      objects = { nums = { 101 }, data = { ['101'] = { desc = 'szary karczmarz', living = true } } },
    })
    stub.fireEvent('gmcp.char.info', 'gmcp.char.info')
    stub.fireEvent('gmcp.char.options', 'gmcp.char.options')
    stub.fireEvent('gmcp.objects.nums', 'gmcp.objects.nums')
    stub.fireEvent('gmcp.objects.data', 'gmcp.objects.data')

    local foundSet0 = false
    for _, s in ipairs(stub.state.sends) do if s.cmd == 'opcje szerokosc 0' and s.show == false then foundSet0 = true end end
    assert(foundSet0, 'width auto 0 command sent via GMCP options flow')

    h.eq(app.handleAsAshInput('as szepnij szary karczmarz probka'), true)
    local foundWhisper = nil
    for _, s in ipairs(stub.state.sends) do if s.cmd:sub(1, #'szepnij szary karczmarz ') == 'szepnij szary karczmarz ' then foundWhisper = s end end
    assert(foundWhisper ~= nil, 'szepnij target matched from GMCP objects')
    local wire = foundWhisper.cmd:sub(#'szepnij szary karczmarz ' + 1)
    h.eq(codec.decodePayload(wire, { defaultDialectId = 0 }).text, 'probka')
    app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "per-character files live directly in getMudletHomeDir, pre-id stays RAM-only, reload uses cached key with 0 scrypt", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    h.eq(app.getRuntime().getCharacterId(), nil)
    app.handleCommandInput('/arksylab haslo haslo przed identyfikacja')
    h.eq(app.getRuntime().getCharacterId(), nil)
    h.eq(io.open(info.charFile(7001), 'rb'), nil, 'no char file before id known')

    rawset(_G, 'gmcp', { char = { info = { id = 7001, race = 'elf' } } })
    stub.fireEvent('gmcp.char.info', 'gmcp.char.info')
    h.eq(app.getRuntime().getCharacterId(), 7001)
    h.eq(app.getRuntime().getState().hasPassphrase(), false, 'pre-id passphrase from memory session is not leaked into char store')
    app.handleCommandInput('/arksylab haslo zapisane haslo chara')
    h.eq(app.getRuntime().getState().hasPassphrase(), true)
    app.handleCommandInput('/arksylab kolory otwarte #112233')
    local f = io.open(info.charFile(7001), 'rb')
    assert(f ~= nil, 'character store file created directly in getMudletHomeDir')
    f:close()
    local savedKey = app.getRuntime().getState().getKey()
    app.destroy()
    h.eq(stub.pendingTimerCount(), 0)

    -- fresh app instance simulating package reload with GMCP mirror already populated
    local info2 = makeAppEnv(stub, { home = info.home })
    local scryptBefore = info2.scryptCalls()
    info2.app.start()
    h.eq(info2.app.getRuntime().getCharacterId(), 7001)
    h.eq(info2.app.getRuntime().getState().hasPassphrase(), true)
    h.eq(info2.app.getRuntime().getState().getColors().open, '#112233')
    h.eq(info2.app.getRuntime().getState().getKey(), savedKey)
    h.eq(info2.scryptCalls() - scryptBefore, 0, 'cached derivedKey loaded with zero new scrypt derivations')
    info2.app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "color popup follows character switches via dynamic state proxy", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    rawset(_G, 'gmcp', { char = { info = { id = 9001, race = 'elf' } } })
    stub.fireEvent('gmcp.char.info', 'gmcp.char.info')
    app.handleCommandInput('/arksylab kolory haslowe') -- opens popup on keyed target for char 9001
    rawset(_G, 'gmcp', { char = { info = { id = 9002, race = 'gnom' } } })
    stub.fireEvent('gmcp.char.info', 'gmcp.char.info') -- switch to char 9002 while popup open
    -- click a swatch on the still-built labels
    local clicked = false
    for name, lbl in pairs(stub.state.geyserLabels) do
      if name:match('probka_3$') then lbl:click(); clicked = true end
    end
    assert(clicked)
    h.eq(app.getRuntime().getState().getColors().keyed, '#333333', 'swatch set color on NEW current character 9002')
    info.app.destroy()
    cleanupHomeFiles(info.home)
  end },

  { name = "sysUninstallPackage only destroys for own package name; sysExitEvent destroys cleanly", fn = function(stub)
    local info = makeAppEnv(stub)
    local app = info.app
    app.start()
    stub.fireEvent('sysUninstallPackage', 'arkadia_mudlet_arkszept')
    h.eq(app.isDestroyed(), false, 'other package uninstall does not destroy us')
    stub.fireEvent('sysUninstallPackage', 'arkadia_mudlet_arksylab')
    h.eq(app.isDestroyed(), true)
    h.eq(stub.itemCount('alias'), 0)

    local info2 = makeAppEnv(stub, { home = info.home })
    info2.app.start()
    stub.fireEvent('sysExitEvent')
    h.eq(info2.app.isDestroyed(), true)
    h.eq(stub.handlerCount(), 0)
    cleanupHomeFiles(info.home)
  end },
}
