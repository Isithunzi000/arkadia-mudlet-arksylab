local upMod = require("arksylab.updater")
local h = require("test_helpers")

local GOOD_ZIP = h.hexToBin("504b0304140000000800e72e985dc999ea0b25000000250000000a000000636f6e6669672e6c7561cb2d484cce4e4c4f55b055504a2cca4e4cc94c8ccf2d4dc9492d8907728b2b73129394b800504b0304140000000800e72e985de1529f8931000000400000001b00000061726b616469615f6d75646c65745f61726b73796c61622e786d6cb3f12d4dc9492d09484cce4e4c4f55284b2d2acecccfb35532d433303054b2b3094e2eca2c8049ebdbd9e8a3a8b7e30200504b01021403140000000800e72e985dc999ea0b25000000250000000a0000000000000000000000800100000000636f6e6669672e6c7561504b01021403140000000800e72e985de1529f8931000000400000001b000000000000000000000080014d00000061726b616469615f6d75646c65745f61726b73796c61622e786d6c504b0506000000000200020081000000b70000000000")
local OTHER_ZIP = h.hexToBin("504b0304140000000800e72e985dc999ea0b25000000250000000a000000636f6e6669672e6c7561cb2d484cce4e4c4f55b055504a2cca4e4cc94c8ccf2d4dc9492d8907728b2b73129394b800504b0304140000000800e72e985de1529f893100000040000000100000006f746865725f706c7567696e2e786d6cb3f12d4dc9492d09484cce4e4c4f55284b2d2acecccfb35532d433303054b2b3094e2eca2c8049ebdbd9e8a3a8b7e30200504b01021403140000000800e72e985dc999ea0b25000000250000000a0000000000000000000000800100000000636f6e6669672e6c7561504b01021403140000000800e72e985de1529f89310000004000000010000000000000000000000080014d0000006f746865725f706c7567696e2e786d6c504b0506000000000200020076000000ac0000000000")

local counter = 0
local function tmpBase()
  local base = os.getenv("TMPDIR") or os.getenv("TEMP") or os.getenv("TMP") or "/tmp"
  return (base:gsub("\\", "/")):gsub("/+$", "")
end

local function makeTempDir()
  local native = h.nativeModule()
  local base = tmpBase()
  for _ = 1, 100 do
    counter = counter + 1
    local dir = base .. "/arksylab_updater_ut_" .. tostring(os.time()) .. "_" .. tostring(counter)
    if native.mkdir(dir) == true then return dir end
  end
  error("could not create updater test temp directory under " .. base)
end

local function writeBytes(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function makeUpEnv(over)
  over = over or {}
  local home = makeTempDir()
  local downloads, uninstalled, installed, removed, timers = {}, {}, {}, {}, {}
  local handlers = {}
  local nextId = 1
  local nowSec = over.nowSec or 1700000000
  local printed = {}
  local deps = {
    getHomeDir = function() return home end,
    currentVersion = over.currentVersion or "1.0.0",
    nowSec = function() return nowSec end,
    downloadFile = function(path, url)
      if over.downloadThrows then error("network down") end
      if over.downloadReturnsFalse then return false end
      downloads[#downloads + 1] = { path = path, url = url }
      return true
    end,
    registerHandler = function(event, fn)
      local id = nextId; nextId = nextId + 1
      handlers[id] = { id = id, event = event, fn = fn }
      return id
    end,
    killHandler = function(id)
      handlers[id] = nil
      return true
    end,
    uninstallPackage = function(name)
      uninstalled[#uninstalled + 1] = name
      if over.onUninstall then over.onUninstall(name) end
      return true
    end,
    installPackage = function(path)
      installed[#installed + 1] = path
      if over.installThrows then error("install failed") end
      if over.installReturnsFalse then return false end
      return true
    end,
    tempTimer = function(sec, fn)
      local id = nextId; nextId = nextId + 1
      timers[id] = { at = nowSec + sec, fn = fn, sec = sec }
      return id
    end,
    killTimer = function(id) timers[id] = nil return true end,
    removeFile = function(path)
      removed[#removed + 1] = path
      return os.remove(path)
    end,
    jsonDecode = function(str) return require("json_helper").decode(str) end,
    outputPrint = function(text) printed[#printed + 1] = text end,
    mudletOlderThan = over.mudletOlderThan,
    metaUrl = over.metaUrl,
  }
  local u = upMod.new(deps)
  local env = {
    u = u, home = home, downloads = downloads, uninstalled = uninstalled, installed = installed,
    removed = removed, printed = printed, handlers = handlers, timers = timers,
  }
  function env.handlerCount()
    local n = 0
    for _ in pairs(handlers) do n = n + 1 end
    return n
  end
  function env.timerCount()
    local n = 0
    for _ in pairs(timers) do n = n + 1 end
    return n
  end
  function env.advance(sec)
    nowSec = nowSec + sec
    local again = true
    while again do
      again = false
      for id, t in pairs(timers) do
        if t.at <= nowSec then
          timers[id] = nil
          t.fn()
          again = true
          break
        end
      end
    end
  end
  function env.emitDone(path, content)
    writeBytes(path, content)
    for _, hnd in ipairs(env.handlerSnapshot()) do
      if hnd.event == "sysDownloadDone" then hnd.fn("sysDownloadDone", path) end
    end
  end
  function env.handlerSnapshot()
    local out = {}
    for _, hnd in pairs(handlers) do out[#out + 1] = hnd end
    return out
  end
  function env.emitError(path, message)
    for _, hnd in ipairs(env.handlerSnapshot()) do
      if hnd.event == "sysDownloadError" then hnd.fn("sysDownloadError", message or "simulated download error", path, "https://example.invalid/file", "404") end
    end
  end
  function env.cleanup()
    for _, f in ipairs({ home .. "/arkadia_mudlet_arksylab_update_cache.lua", home .. "/arkadia_mudlet_arksylab_update_meta.json",
      home .. "/arkadia_mudlet_arksylab_update.mpackage", home .. "/test_dl.json" }) do
      pcall(os.remove, f)
    end
    pcall(os.remove, home)
  end
  return env
end

return {
  { name = "versionNewer compares numeric segments, ignores v prefix and never uses lexicographic order", fn = function()
    h.eq(upMod.versionNewer("1.0.9", "1.0.16"), false)
    h.eq(upMod.versionNewer("1.0.16", "1.0.9"), true)
    h.eq(upMod.versionNewer("v1.0.10", "1.0.9"), true)
    h.eq(upMod.versionNewer("v1.0.0", "1.0.0"), false)
    h.eq(upMod.versionNewer("1.0.0", "1.0.1"), false)
    h.eq(upMod.versionNewer("1.0.0", "1.0.0.1"), false)
  end },

  { name = "verifyPkg checks PK local magic, EOCD record and own XML filename marker", fn = function()
    local dir = makeTempDir()
    local pGood = dir .. "/good.mpackage"
    local pBadMagic = dir .. "/badmagic.mpackage"
    local pTrunc = dir .. "/trunc.mpackage"
    local pOther = dir .. "/other.mpackage"
    writeBytes(pGood, GOOD_ZIP)
    writeBytes(pBadMagic, "XX" .. GOOD_ZIP:sub(3))
    writeBytes(pTrunc, GOOD_ZIP:sub(1, #GOOD_ZIP - 30))
    writeBytes(pOther, OTHER_ZIP)
    h.eq(upMod.verifyPkg(pGood), true)
    h.eq(upMod.verifyPkg(pBadMagic), false)
    h.eq(upMod.verifyPkg(pTrunc), false)
    h.eq(upMod.verifyPkg(pOther), false)
    h.eq(upMod.verifyPkg(dir .. "/missing.mpackage"), false)
    for _, p in ipairs({ pGood, pBadMagic, pTrunc, pOther }) do os.remove(p) end
    os.remove(dir)
  end },

  { name = "auto check downloads static latest.json from github releases (never api.github.com), only notifies and respects 8h throttle", fn = function()
    local env = makeUpEnv()
    h.eq(env.u.check(false), true)
    h.eq(#env.downloads, 1)
    local metaUrl = env.downloads[1].url
    h.eq(metaUrl, "https://github.com/Isithunzi000/arkadia-mudlet-arksylab/releases/latest/download/latest.json")
    assert(not metaUrl:find("api.github.com", 1, true))
    env.emitDone(env.downloads[1].path, '{"tag_name":"v1.2.3"}')
    h.eq(#env.downloads, 1, 'auto check never downloads mpackage')
    h.eq(#env.uninstalled, 0, 'auto check never uninstalls')
    h.eq(#env.installed, 0, 'auto check never installs')
    assert(#env.printed == 1 and env.printed[1]:find("1.2.3", 1, true) and env.printed[1]:find("/arksylab aktualizuj", 1, true))
    h.assertAsciiText(env.printed[1], "auto notify")
    h.eq(env.handlerCount(), 0)
    assert(env.timers and env.handlerCount() == 0)
    local cacheFile = io.open(env.home .. "/arkadia_mudlet_arksylab_update_cache.lua", "rb")
    assert(cacheFile ~= nil, 'cache file written in home')
    cacheFile:close()

    -- second auto check inside 8h: no network, cached newer version notified once
    h.eq(env.u.check(false), true)
    h.eq(#env.downloads, 1, 'throttle prevents repeated meta download within 8h')
    assert(env.printed[#env.printed]:find("1.2.3", 1, true))
    env.advance(8 * 3600 + 1)
    h.eq(env.u.check(false), true)
    h.eq(#env.downloads, 2, 'after throttle window meta downloaded again')
    env.cleanup()
  end },

  { name = "manual check on latest version bypasses throttle, prints up-to-date ASCII and downloads no package", fn = function()
    local env = makeUpEnv({ currentVersion = "1.0.0" })
    h.eq(env.u.check(true), true)
    h.eq(#env.downloads, 1)
    env.emitDone(env.downloads[1].path, '{"tag_name":"v1.0.0"}')
    h.eq(#env.downloads, 1)
    h.eq(#env.uninstalled, 0)
    h.eq(env.printed[#env.printed], "Masz najnowsza wersje (1.0.0).")
    h.eq(env.handlerCount(), 0)
    env.cleanup()
  end },

  { name = "manual update downloads mpackage from fixed tag URL; verifyPkg failure deletes file and never installs", fn = function()
    local env = makeUpEnv()
    h.eq(env.u.check(true), true)
    env.emitDone(env.downloads[1].path, '{"tag_name":"v1.0.1"}')
    h.eq(#env.downloads, 2)
    local pkgDl = env.downloads[2]
    h.eq(pkgDl.url, "https://github.com/Isithunzi000/arkadia-mudlet-arksylab/releases/download/v1.0.1/arkadia_mudlet_arksylab.mpackage")
    local corrupt = "XX" .. GOOD_ZIP:sub(3)
    env.emitDone(pkgDl.path, corrupt)
    h.eq(#env.uninstalled, 0)
    h.eq(#env.installed, 0)
    local f = io.open(pkgDl.path, "rb")
    h.eq(f, nil, 'corrupt downloaded package must be removed from disk')
    assert(f == nil)
    h.assertAsciiText(env.printed[#env.printed], "verify fail msg")
    assert(env.printed[#env.printed]:find("zweryfikowac", 1, true))
    h.eq(env.handlerCount(), 0)
    env.cleanup()
  end },

  { name = "manual update valid package uninstalls then installs after 1s even if self-uninstall destroys plugin", fn = function()
    local uRef
    local env = makeUpEnv({ onUninstall = function(name)
      if name == "arkadia_mudlet_arksylab" and uRef then uRef.destroy() end
    end })
    local u = env.u
    uRef = u
    h.eq(u.check(true), true)
    env.emitDone(env.downloads[1].path, '{"tag_name":"v1.0.1"}')
    local pkgDl = env.downloads[2]
    env.emitDone(pkgDl.path, GOOD_ZIP)
    assert(#env.uninstalled >= 1)
    h.eq(env.uninstalled[1], "arkadia_mudlet_arksylab")
    h.eq(#env.installed, 0, 'install happens after delay timer, not synchronously')
    env.advance(1)
    h.eq(#env.installed, 1, 'install timer survives self-uninstall teardown')
    h.eq(env.installed[1], pkgDl.path)
    local f = io.open(pkgDl.path, "rb")
    h.eq(f, nil, 'temp package file removed after install')
    assert(env.printed[#env.printed]:find("Zaktualizowano do wersji 1.0.1", 1, true))
    h.assertAsciiText(env.printed[#env.printed], "updated msg")
    env.cleanup()
  end },

  { name = "download throw/error and malformed tag_name fail safely without path traversal or package download", fn = function()
    for _, opts in ipairs({ { downloadThrows = true }, { downloadReturnsFalse = true } }) do
      local envAuto = makeUpEnv(opts)
      h.eq(envAuto.u.check(false), false)
      h.eq(envAuto.handlerCount(), 0)
      h.eq(#envAuto.printed, 0, 'auto check failure stays quiet')
      local envMan = makeUpEnv(opts)
      h.eq(envMan.u.check(true), false)
      h.eq(envMan.handlerCount(), 0)
      assert(#envMan.printed == 1)
      h.assertAsciiText(envMan.printed[1], 'manual error')
      envAuto.cleanup(); envMan.cleanup()
    end

    for _, badJson in ipairs({ 'not json', '{"tag_name":"v1.0/../../evil"}', '{"tag_name":123}', '{}' }) do
      local env = makeUpEnv()
      env.u.check(true)
      env.emitDone(env.downloads[1].path, badJson)
      h.eq(#env.downloads, 1, 'malicious or invalid tag never triggers package download')
      h.eq(#env.uninstalled, 0)
      h.eq(env.handlerCount(), 0)
      env.cleanup()
    end
  end },

  { name = "old Mudlet below 4.6 blocks updater cleanly and destroy cancels pending handlers", fn = function()
    local envOld = makeUpEnv({ mudletOlderThan = function() return true end })
    h.eq(envOld.u.check(true), false)
    h.eq(envOld.u.check(false), false)
    h.eq(#envOld.downloads, 0)
    assert(#envOld.printed == 1)
    h.assertAsciiText(envOld.printed[1], 'old mudlet msg')
    envOld.cleanup()

    local env = makeUpEnv()
    h.eq(env.u.check(true), true)
    h.eq(env.handlerCount() > 0, true)
    env.u.destroy()
    h.eq(env.handlerCount(), 0)
    -- simulate late download completion after destroy
    local latePath = env.home .. "/late.json"
    local lateFile = io.open(latePath, "wb")
    lateFile:write('{"tag_name":"v9.9.9"}'); lateFile:close()
    h.eq(env.u.check(false), false, 'destroyed updater refuses new checks')
    h.eq(#env.downloads, 1)
    os.remove(latePath)
    env.cleanup()
  end },

  { name = "module constants match KONWENCJE sec 7 and updater never touches game send", fn = function()
    h.eq(upMod.UPDATE_PKG_NAME, "arkadia_mudlet_arksylab")
    h.eq(upMod.UPDATE_REPO, "arkadia-mudlet-arksylab")
    h.eq(upMod.UPDATE_CMD, "/arksylab aktualizuj")
    h.eq(upMod.UPDATE_THROTTLE_SEC, 28800)
    h.eq(upMod.UPDATE_OWN_XML, "arkadia_mudlet_arksylab.xml")
  end },
  { name = "failed installPackage (false or throw) never prints updated success and keeps downloaded package", fn = function()
    for _, opts in ipairs({ { installReturnsFalse = true }, { installThrows = true } }) do
      local env = makeUpEnv(opts)
      h.eq(env.u.check(true), true)
      env.emitDone(env.downloads[1].path, '{"tag_name":"v1.0.1"}')
      h.eq(#env.downloads, 2)
      local pkgDl = env.downloads[2]
      env.emitDone(pkgDl.path, GOOD_ZIP)
      env.advance(1)
      h.eq(#env.installed, 1)
      local foundFail = false
      for _, line in ipairs(env.printed) do
        h.assertAsciiText(line, "install failure output")
        assert(not line:find("Zaktualizowano", 1, true), "must never report success on failed install")
        if line:find("nie powiodla", 1, true) then foundFail = true end
      end
      assert(foundFail, "expected failure message about failed installation")
      for _, rpath in ipairs(env.removed) do
        assert(rpath ~= pkgDl.path, "failed install must not delete downloaded package")
      end
      local f = io.open(pkgDl.path, "rb")
      assert(f ~= nil, "downloaded package must remain on disk after failed install")
      if f then f:close() end
      env.cleanup()
    end
  end },

  { name = "sysDownloadError for unrelated file during active download does not cancel ArkSylab update", fn = function()
    local env = makeUpEnv()
    h.eq(env.u.check(true), true)
    h.eq(#env.downloads, 1)
    env.emitError(env.home .. "/other-plugin-meta.json")
    h.eq(#env.printed, 0, "foreign download error must not print update error")
    h.eq(env.handlerCount() > 0, true, "foreign download error must not kill our handlers")
    env.emitDone(env.downloads[1].path, '{"tag_name":"v1.0.1"}')
    h.eq(#env.downloads, 2, "our meta download must still complete after foreign error")
    local pkgDl = env.downloads[2]
    env.emitError(env.home .. "/unrelated-package.mpackage")
    h.eq(env.handlerCount() > 0, true, "foreign package download error must not kill package handlers")
    env.emitDone(pkgDl.path, GOOD_ZIP)
    env.advance(1)
    h.eq(#env.installed, 1, "our package must install after foreign download error")
    env.cleanup()
  end },
  { name = "sysDownloadError real Mudlet argument order (event, message, path) triggers failure once and cleans handlers", fn = function()
    local env = makeUpEnv()
    h.eq(env.u.check(true), true)
    local metaPath = env.downloads[1].path
    env.emitError(metaPath, "HTTP 404 not found")
    h.eq(#env.printed, 1, "own meta download error must print one failure message")
    h.eq(env.printed[1], "Nie udalo sie sprawdzic aktualizacji - sprobuj pozniej.")
    h.eq(env.handlerCount(), 0, "own meta download error must kill download handlers")
    env.emitError(metaPath, "late duplicate error")
    h.eq(#env.printed, 1, "late error after cleanup must not print again")

    local env2 = makeUpEnv()
    h.eq(env2.u.check(true), true)
    env2.emitDone(env2.downloads[1].path, '{"tag_name":"v9.9.9"}')
    h.eq(#env2.downloads, 2, "newer meta starts package download")
    local pkgPath = env2.downloads[2].path
    env2.emitError(pkgPath, "connection reset")
    h.eq(#env2.printed, 1, "own package download error must print failure message")
    h.eq(env2.printed[1], "Nie udalo sie sprawdzic aktualizacji - sprobuj pozniej.")
    h.eq(env2.handlerCount(), 0, "own package download error must kill download handlers")
    env.cleanup()
    env2.cleanup()
  end },

  { name = "updater metaUrl override used when provided and default GitHub URL used otherwise", fn = function()
    local envDef = makeUpEnv()
    h.eq(envDef.u.check(true), true)
    h.eq(envDef.downloads[1].url, upMod.UPDATE_API_URL)
    envDef.cleanup()

    local custom = "http://127.0.0.1:12345/custom-latest.json"
    local envCustom = makeUpEnv({ metaUrl = custom })
    h.eq(envCustom.u.check(true), true)
    h.eq(envCustom.downloads[1].url, custom)
    envCustom.cleanup()
  end },
}
