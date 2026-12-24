-- ArkSylab package updater for Mudlet (KONWENCJE section 7).
-- Static latest.json from GitHub Releases (never api.github.com), 8h throttle and profile cache,
-- silent startup check with notification only, manual /arksylab aktualizuj with verifyPkg before
-- install. All player-visible strings are pure ASCII and updater never sends game commands.

local safedata = require('arksylab.safedata')

local M = {}

local UPDATE_REPO = 'arkadia-mudlet-arksylab'
local UPDATE_PKG_NAME = 'arkadia_mudlet_arksylab'
local UPDATE_CMD = '/arksylab aktualizuj'
local UPDATE_THROTTLE_SEC = 8 * 3600
local UPDATE_API_URL = 'https://github.com/Isithunzi000/' .. UPDATE_REPO .. '/releases/latest/download/latest.json'
local UPDATE_OWN_XML = 'arkadia_mudlet_arksylab.xml'
local UPDATE_PKG_ASSET = 'arkadia_mudlet_arksylab.mpackage'
local ZIP_MAGIC_LFH = 'PK' .. string.char(3, 4)
local ZIP_MAGIC_EOCD = 'PK' .. string.char(5, 6)

M.UPDATE_REPO = UPDATE_REPO
M.UPDATE_PKG_NAME = UPDATE_PKG_NAME
M.UPDATE_CMD = UPDATE_CMD
M.UPDATE_THROTTLE_SEC = UPDATE_THROTTLE_SEC
M.UPDATE_API_URL = UPDATE_API_URL
M.UPDATE_OWN_XML = UPDATE_OWN_XML

function M.versionNewer(a, b)
  local function parts(v)
    local out = {}
    for seg in tostring(v):gsub('^v', ''):gmatch('[^%.]+') do
      out[#out + 1] = tonumber(seg:match('^%d+')) or 0
    end
    return out
  end
  local pa, pb = parts(a), parts(b)
  local n = math.max(#pa, #pb)
  for i = 1, n do
    local x, y = pa[i] or 0, pb[i] or 0
    if x ~= y then return x > y end
  end
  return false
end

function M.verifyPkg(path)
  local f = io.open(path, 'rb')
  if not f then return false end
  local data = f:read('*a') or ''
  f:close()
  if #data < 8 then return false end
  if data:sub(1, 4) ~= ZIP_MAGIC_LFH then return false end
  local tail = data:sub(math.max(1, #data - 64 * 1024))
  if not tail:find(ZIP_MAGIC_EOCD, 1, true) then return false end
  if not data:find(UPDATE_OWN_XML, 1, true) then return false end
  return true
end

local function defaultJsonDecode(s)
  local g = rawget(_G, 'json_to_value')
  if type(g) == 'function' then return g(s) end
  local y = rawget(_G, 'yajl')
  if type(y) == 'table' and type(y.to_value) == 'function' then return y.to_value(s) end
  return nil
end

function M.new(deps)
  deps = deps or {}
  local function getHome()
    if type(deps.getHomeDir) == 'function' then return tostring(deps.getHomeDir()) end
    return tostring(getMudletHomeDir())
  end
  local function getVersion()
    if type(deps.getVersion) == 'function' then return tostring(deps.getVersion()) end
    if type(deps.currentVersion) == 'string' and deps.currentVersion ~= '' then return deps.currentVersion end
    local ok, v = pcall(require, 'arksylab.version')
    if ok then return tostring(v) end
    return '0.0.0'
  end
  local downloadFn = deps.downloadFile or function(path, url) return downloadFile(path, url) end
  local regHandler = deps.registerHandler or function(ev, fn) return registerAnonymousEventHandler(ev, fn) end
  local killHandler = deps.killHandler or function(id) return killAnonymousEventHandler(id) end
  local uninstallPkg = deps.uninstallPackage or function(name) return uninstallPackage(name) end
  local installPkg = deps.installPackage or function(path) return installPackage(path) end
  local timerFn = deps.tempTimer or function(sec, fn) return tempTimer(sec, fn) end
  local removeFn = deps.removeFile or function(p) return os.remove(p) end
  local nowSecFn = deps.nowSec or function() return os.time() end
  local jsonDecode = deps.jsonDecode or defaultJsonDecode
  local mudletOldFn = deps.mudletOlderThan or rawget(_G, 'mudletOlderThan')

  local handlerIds = {}
  local metaPath, pkgPath, pendingVersion = nil, nil, nil
  local manual = false
  local destroyed = false

  local function say(text)
    if type(deps.outputPrint) == 'function' then pcall(deps.outputPrint, text) end
  end

  local function killHandlers()
    for _, id in ipairs(handlerIds) do pcall(killHandler, id) end
    handlerIds = {}
  end

  local function cachePath() return getHome() .. '/arkadia_mudlet_arksylab_update_cache.lua' end

  local function cacheRead()
    local f = io.open(cachePath(), 'rb')
    if not f then return {} end
    local raw = f:read('*a') or ''
    f:close()
    local ok, t = pcall(safedata.loadDataText, raw)
    if ok and type(t) == 'table' then return t end
    return {}
  end

  local function cacheWrite(latest)
    local ok, body = pcall(safedata.serialize, { lastCheck = nowSecFn(), knownLatest = latest })
    if not ok or type(body) ~= 'string' then return end
    local path = cachePath()
    local tmp = path .. '.tmp'
    local f = io.open(tmp, 'wb')
    if not f then return end
    f:write(body)
    f:close()
    os.remove(path)
    pcall(os.rename, tmp, path)
  end

  local function notifyNew(latest)
    say('Dostepna nowa wersja ' .. tostring(latest) .. ' (masz ' .. getVersion() .. '). Wpisz ' .. UPDATE_CMD .. ' aby zaktualizowac.')
  end

  local function failGeneric()
    if manual then say('Nie udalo sie sprawdzic aktualizacji - sprobuj pozniej.') end
  end

  local onMetaDone, onPkgDone, onError

  local function startDownload(path, url, doneFn)
    metaPath = (doneFn == onMetaDone) and path or metaPath
    pkgPath = (doneFn == onPkgDone) and path or pkgPath
    local okH1, id1 = pcall(regHandler, 'sysDownloadDone', doneFn)
    if okH1 and id1 ~= nil then handlerIds[#handlerIds + 1] = id1 end
    local okH2, id2 = pcall(regHandler, 'sysDownloadError', onError)
    if okH2 and id2 ~= nil then handlerIds[#handlerIds + 1] = id2 end
    local okD, resD = pcall(downloadFn, path, url)
    if not okD or resD == false then
      killHandlers()
      failGeneric()
      return false
    end
    return true
  end

  onMetaDone = function(_, path)
    if destroyed or path == nil or path ~= metaPath then return end
    local donePath = path
    metaPath = nil
    killHandlers()
    local body = nil
    local f = io.open(donePath, 'rb')
    if f then body = f:read('*a'); f:close() end
    pcall(os.remove, donePath)
    local okJ, meta = pcall(jsonDecode, tostring(body or ''))
    if not okJ or type(meta) ~= 'table' or type(meta.tag_name) ~= 'string'
        or not meta.tag_name:match('^v%d+%.%d+%.%d+$') then
      failGeneric()
      return
    end
    local latest = meta.tag_name:sub(2)
    cacheWrite(latest)
    if not M.versionNewer(latest, getVersion()) then
      if manual then say('Masz najnowsza wersje (' .. getVersion() .. ').') end
      return
    end
    if not manual then
      notifyNew(latest)
      return
    end
    pendingVersion = latest
    local url = 'https://github.com/Isithunzi000/' .. UPDATE_REPO .. '/releases/download/v' .. latest .. '/' .. UPDATE_PKG_ASSET
    local target = getHome() .. '/arkadia_mudlet_arksylab_update.mpackage'
    startDownload(target, url, onPkgDone)
  end

  onPkgDone = function(_, path)
    if destroyed or path == nil or path ~= pkgPath then return end
    local donePath = path
    pkgPath = nil
    local v = pendingVersion
    pendingVersion = nil
    killHandlers()
    if not M.verifyPkg(donePath) then
      pcall(removeFn, donePath)
      say('Nie udalo sie zweryfikowac pobranej paczki (usunieto podejrzany plik).')
      return
    end
    pcall(uninstallPkg, UPDATE_PKG_NAME)
    pcall(uninstallPkg, 'arksylab_update')
    -- Timer scheduled AFTER uninstallPackage so package timer cleanup cannot remove it;
    -- deliberately untracked by destroy() so self-uninstall cannot cancel the pending install.
    timerFn(1, function()
      local okCall, okInstall = pcall(installPkg, donePath)
      if okCall and okInstall ~= false then
        pcall(removeFn, donePath)
        if type(deps.outputPrint) == 'function' then
          pcall(deps.outputPrint, 'Zaktualizowano do wersji ' .. tostring(v) .. '. Zrestartuj Mudleta.')
        end
      else
        say('Instalacja aktualizacji nie powiodla sie. Pobrana paczka zostala zachowana - zainstaluj ja recznie lub sprobuj ponownie.')
      end
    end)
  end

  onError = function(_, _errMsg, path)
    if destroyed then return end
    if path ~= metaPath and path ~= pkgPath then return end
    killHandlers()
    metaPath = nil
    pkgPath = nil
    pendingVersion = nil
    failGeneric()
  end

  local u = {}

  function u.check(isManual)
    if destroyed then return false end
    manual = isManual == true
    if type(mudletOldFn) == 'function' then
      local okOld, old = pcall(mudletOldFn, 4, 6)
      if okOld and old then
        if manual then say('Aktualizator wymaga Mudleta 4.6 lub nowszego.') end
        return false
      end
    end
    if not manual then
      local cache = cacheRead()
      local lastCheck = tonumber(cache.lastCheck) or 0
      if nowSecFn() - lastCheck < UPDATE_THROTTLE_SEC then
        if type(cache.knownLatest) == 'string' and M.versionNewer(cache.knownLatest, getVersion()) then
          notifyNew(cache.knownLatest)
        end
        return true
      end
    end
    killHandlers()
    metaPath = getHome() .. '/arkadia_mudlet_arksylab_update_meta.json'
    pkgPath = nil
    pendingVersion = nil
    return startDownload(metaPath, deps.metaUrl or UPDATE_API_URL, onMetaDone)
  end

  function u.destroy()
    if destroyed then return end
    destroyed = true
    killHandlers()
    metaPath = nil
    pkgPath = nil
    pendingVersion = nil
  end

  return u
end

return M
