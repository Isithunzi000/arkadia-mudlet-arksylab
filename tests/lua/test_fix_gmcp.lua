-- Regression tests for GMCP lowercase package names, disk persistence, width filtering and Core.Supports.Add Objects.
local appMod = require("arksylab.app")
local widthCtrlMod = require("arksylab.adapter.widthController")
local m = require("arksylab.messages")
local h = require("test_helpers")

local function makeTempHome()
  local base = (os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"):gsub("\\", "/"):gsub("/+$", "")
  local d = base .. "/arksylab_gmcp101_home_" .. tostring(os.time()) .. "_" .. tostring(math.floor(os.clock() * 1000000))
  local native = h.nativeModule()
  native.mkdir(d)
  return d
end

local function cleanupHome(home)
  for _, id in ipairs({ 9201, 9202, 9203, 9301 }) do
    pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua")
    pcall(os.remove, home .. "/arksylab_char_" .. tostring(id) .. ".lua.tmp")
  end
  pcall(os.remove, home .. "/arkadia_mudlet_arksylab_update_cache.lua")
  pcall(os.remove, home)
end

local function startApp(stub, depsOver)
  local home = makeTempHome()
  local native = h.nativeModule()
  stub.setHome(home)
  local deps = {
    native = native,
    clock = h.makeClock(),
    version = "1.0.5",
    updaterDeps = {
      downloadFile = function() return true end,
      registerHandler = function(ev, fn) return registerAnonymousEventHandler(ev, fn) end,
      killHandler = function(id) return killAnonymousEventHandler(id) end,
      tempTimer = function(sec, fn) return tempTimer(sec, fn) end,
      removeFile = function(p) return os.remove(p) end,
      getHomeDir = function() return home end,
    },
  }
  for k, v in pairs(depsOver or {}) do deps[k] = v end
  local app = appMod.new(_G, deps)
  app.start()
  return app, home
end

local function countGmcpMsg(stub, name, what)
  local n = 0
  for _, entry in ipairs(stub.state.gmcpSent) do
    if entry.msg == name and (what == nil or entry.what == what) then n = n + 1 end
  end
  return n
end

return {
  { name = "lowercase GMCP char.info on live path sets character, persists store to disk and resolves dialect auto", fn = function(stub)
    local app, home = startApp(stub)
    rawset(_G, "gmcp", { char = { info = { id = 9201, race = "gnom", name = "Alabaster" } } })
    stub.fireEvent("gmcp.char.info", "gmcp.char.info")

    h.eq(app.getRuntime().getCharacterId(), 9201, "character id picked from lowercase char.info")
    h.eq(app.getRuntime().isMemoryOnly(), false, "session leaves memoryOnly after Char.Info id")
    app.handleCommandInput("/arksylab kolory otwarte #112233")
    local f = io.open(home .. "/arksylab_char_9201.lua", "rb")
    assert(f ~= nil, "character store file written to disk after lowercase char.info")
    f:close()
    h.eq(app.getRuntime().getState().getDialectName(), "gnom", "dialect auto resolved from lowercase char.info race")
    app.destroy()
    cleanupHome(home)
  end },

  { name = "startup seeding reads lowercase gmcp mirror when package loads mid-session", fn = function(stub)
    rawset(_G, "gmcp", {
      char = { info = { id = 9202, race = "elf" }, options = { screen_width = 120 } },
      objects = { nums = { 101 }, data = { ["101"] = { desc = "stary stol", living = false } } },
    })
    local app, home = startApp(stub)
    h.eq(app.getRuntime().getCharacterId(), 9202)
    h.eq(app.getRuntime().getState().getDialectName(), "elf")
    h.eq(app.getRuntime().getObjectsCount(), 1)
    app.destroy()
    cleanupHome(home)
    rawset(_G, "gmcp", nil)
  end },

  { name = "GMCP objects events lowercase feed recipient list and never poll game commands", fn = function(stub)
    local app, home = startApp(stub)
    rawset(_G, "gmcp", {
      objects = { nums = { 101 }, data = { ["101"] = { desc = "szary karczmarz", living = true, avatar = false } } },
    })
    stub.fireEvent("gmcp.objects.nums", "gmcp.objects.nums")
    stub.fireEvent("gmcp.objects.data", "gmcp.objects.data")
    h.eq(app.getRuntime().getObjectsCount(), 1)
    h.eq(app.handleAsAshInput("as szepnij szary karczmarz probka"), true)
    local found = false
    for _, s in ipairs(stub.state.sends) do
      if s.cmd:sub(1, #"szepnij szary karczmarz ") == "szepnij szary karczmarz " then found = true end
    end
    h.eq(found, true)
    app.destroy()
    cleanupHome(home)
  end },

  { name = "GMCP char.options lowercase filters parent events from char.options.info and handles missing table", fn = function(stub)
    local app, home = startApp(stub)
    rawset(_G, "gmcp", { char = { options = { screen_width = 120 } } })
    stub.fireEvent("gmcp.char.options", "gmcp.char.options")
    local beforeCount = #stub.state.sends
    -- char.options.info triggers parent gmcp.char.options event with fullKey second arg
    rawset(_G, "gmcp", { char = { options = { screen_width = 77, info = { screen_width = { 0, 80 } } } } })
    stub.fireEvent("gmcp.char.options", "gmcp.char.options.info")
    local afterInfoSends = #stub.state.sends
    h.eq(afterInfoSends, beforeCount, "no width command from char.options.info parent event")

    -- FullKey matching but missing options table branch:
    rawset(_G, "gmcp", { char = {} })
    stub.fireEvent("gmcp.char.options", "gmcp.char.options")
    app.destroy()
    cleanupHome(home)
  end },

  { name = "Core.Supports.Add requests only Objects module on start and on GMCP sysProtocolEnabled, never Gmcp_msgs", fn = function(stub)
    local app, home = startApp(stub)
    local addsAfterStart = countGmcpMsg(stub, "Core.Supports.Add", '["Objects"]')
    assert(addsAfterStart >= 1, "Core.Supports.Add Objects sent at plugin start")

    stub.fireEvent("sysProtocolEnabled", "GMCP")
    h.eq(countGmcpMsg(stub, "Core.Supports.Add", '["Objects"]'), addsAfterStart + 1)
    stub.fireEvent("sysProtocolEnabled", "MSSP")
    stub.fireEvent("sysProtocolEnabled", "GMCP", "extra")
    local afterExtra = countGmcpMsg(stub, "Core.Supports.Add", '["Objects"]')
    h.eq(afterExtra, addsAfterStart + 2)

    for _, entry in ipairs(stub.state.gmcpSent) do
      assert(not tostring(entry.what or entry.msg):find("Gmcp_msgs", 1, true), "Gmcp_msgs never enabled")
    end

    -- Failure branches of enableObjectsModule: sendGMCP raising (pcall false) and sendGMCP absent.
    stub.state.raiseGmcpError = true
    stub.fireEvent("sysProtocolEnabled", "GMCP")
    stub.state.raiseGmcpError = false

    local savedSendGmcp = rawget(_G, "sendGMCP")
    rawset(_G, "sendGMCP", nil)
    stub.fireEvent("sysProtocolEnabled", "GMCP")
    rawset(_G, "sendGMCP", savedSendGmcp)

    app.destroy()
    cleanupHome(home)
  end },

  { name = "requestGmcp sends lowercase package name with a single argument (no JSON payload)", fn = function(stub)
    local app, home = startApp(stub)
    app.handleCommandInput("/arksylab dialekt auto")
    local foundCharInfo = false
    for _, entry in ipairs(stub.state.gmcpSent) do
      if entry.msg == "char.info" then
        h.eq(entry.what, nil, "char.info sent with one argument")
        foundCharInfo = true
      end
      assert(entry.msg ~= "Char.Info", "no canonicalized uppercase Char.Info request")
    end
    h.eq(foundCharInfo, true, "bare char.info GMCP request sent")
    app.destroy()
    cleanupHome(home)
  end },

  { name = "dialect auto command with unknown mirror prints no pending and confirms dialect.set after GMCP race reply", fn = function(stub)
    rawset(_G, "gmcp", { char = {} })
    local app, home = startApp(stub)
    app.handleCommandInput("/arksylab dialekt auto")
    local setElf = m.translate("dialect.set", { dialect = "elf" }, "pl")
    for _, e in ipairs(stub.state.echoes) do
      local txt = tostring(e[1]):gsub("\n$", "")
      assert(not txt:find("ustalani", 1, true), "no pending resolving notice echoed")
      assert(txt ~= setElf, "dialect.set not echoed before race is known")
    end
    rawset(_G, "gmcp", { char = { info = { id = 9203, race = "elf", name = "Alabaster" } } })
    stub.fireEvent("gmcp.char.info", "gmcp.char.info")
    local setCount = 0
    for _, e in ipairs(stub.state.echoes) do
      local txt = tostring(e[1]):gsub("\n$", "")
      if txt == setElf then setCount = setCount + 1 end
    end
    h.eq(setCount, 1, "race arrival in auto mode prints dialect.set exactly once")
    h.eq(app.getRuntime().getState().getDialectName(), "elf")
    app.destroy()
    cleanupHome(home)
    rawset(_G, "gmcp", nil)
  end },

  { name = "startup with full gmcp mirror mid-session prints dialect.set exactly once (no double session start notice)", fn = function(stub)
    rawset(_G, "gmcp", {
      char = { info = { id = 9202, race = "elf", name = "Alabaster" }, options = { screen_width = 100 } },
    })
    local app, home = startApp(stub)
    local setElf = m.translate("dialect.set", { dialect = "elf" }, "pl")
    local setCount = 0
    for _, e in ipairs(stub.state.echoes) do
      local txt = tostring(e[1]):gsub("\n$", "")
      if txt == setElf then setCount = setCount + 1 end
    end
    h.eq(setCount, 1, "mid-session package load announces resolved dialect exactly once")
    h.eq(app.getRuntime().getCharacterId(), 9202)
    h.eq(app.getRuntime().isMemoryOnly(), false)
    app.destroy()
    cleanupHome(home)
    rawset(_G, "gmcp", nil)
  end },

  { name = "widthController keeps raw payload for reduceWidth and clears mergedOptions cache on start and destroy", fn = function()
    local store = h.makeMemStore()
    local clock = h.makeClock()
    local sent = {}
    local req = {}
    local ctrl = widthCtrlMod.createWidthController({
      store = store,
      clock = clock,
      outputPrint = function() end,
      sendQuiet = function(cmd) sent[#sent + 1] = cmd return true end,
      requestGmcp = function(pkg) req[#req + 1] = pkg return true end,
    })
    -- populate before start so start() clearing loop has entries
    ctrl.handleGmcpPackage("char.options", { screen_width = 120 })
    h.eq(ctrl.getMergedOptions().screen_width, 120)
    ctrl.start()
    h.eq(ctrl.getMergedOptions().screen_width, nil, "mergedOptions cleared on start")

    ctrl.handleGmcpPackage("char.options", { screen_width = 120 })
    ctrl.handleGmcpPackage("char.options", { echo = 1 })
    h.eq(ctrl.getMergedOptions().screen_width, 120)
    h.eq(ctrl.getMergedOptions().echo, 1)
    local copy = ctrl.getMergedOptions()
    copy.screen_width = 999
    h.eq(ctrl.getMergedOptions().screen_width, 120, "getMergedOptions returns copy")

    -- Partial packet without screen_width updates cache but must not be passed to reduceWidth
    -- as if screen_width were present (parity with JS widthController and reduceWidth).
    local traceBefore = #sent + #req
    ctrl.handleGmcpPackage("char.options", { echo = 2 })
    h.eq(ctrl.getMergedOptions().screen_width, 120)
    h.eq(ctrl.getMergedOptions().echo, 2)
    h.eq(#sent + #req, traceBefore, "partial packet must not re-emit width reduction commands")

    ctrl.destroy()
    h.eq(next(ctrl.getMergedOptions()), nil, "mergedOptions cleared on destroy")
  end },
}
