-- Per-character non-key state (colors, echo, dialect) composed with Etap 0 keyring.
-- Keyring owns passphrase/derivedKey persistence and RAM key cache: getKey() never derives.
-- Port of www state.js semantics adapted to keyring + colon store API.

local messagesMod = require('arksylab.messages')
local keyringMod = require('arksylab.keyring')
local syllMod = require('arksylab.syllables')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

M.STORAGE_KEYS = {
  passphrase = 'passphrase',
  colors = 'colors',
  dialect = 'dialect',
  width = 'width',
  echo = 'echo',
}

function M.isValidHexColor(v)
  return type(v) == 'string' and #v == 7 and v:sub(1, 1) == '#' and v:sub(2):match('^%x%x%x%x%x%x$') ~= nil
end

local cachedTables = nil
local function defaultTables()
  if cachedTables == nil then cachedTables = syllMod.loadDefaultDialects() end
  return cachedTables
end

function M.createCharacterState(deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local tables = deps.tables or defaultTables()
  local store = assert(deps.store, 'store required')
  local kr = deps.keyring or keyringMod.new({ store = store, kdf = deps.kdf, kdfOpts = deps.kdfOpts })

  local colors = { open = profile.defaultColors.open, keyed = profile.defaultColors.keyed }
  local echoEnabled = true
  local dialectMode = 'auto'
  local manualRace = nil
  local learnedRace = nil
  local disposed = false
  local unsubscribe = nil

  local function dialectTableForRace(race)
    if race ~= nil and type(race) == 'string' and profile.raceToDialectKey[race] ~= nil then
      local key = profile.raceToDialectKey[race]
      local tab = tables.byKey[key]
      if tab then return { tab = tab, fallback = false } end
    end
    local fbKey = profile.fallbackDialectKey
    local fb = tables.byKey[fbKey]
    assert(fb ~= nil, 'fallback dialect missing: ' .. tostring(fbKey))
    return { tab = fb, fallback = true }
  end

  local function currentDialectInfo()
    local chosenRace = (dialectMode == 'manual') and manualRace or learnedRace
    if dialectMode == 'manual' and manualRace == nil then chosenRace = nil end
    local r = dialectTableForRace(chosenRace)
    return {
      dialectId = r.tab.id,
      dialectKey = r.tab.key,
      dialectName = profile.dialectNames[r.tab.key] or r.tab.key,
      fallback = (dialectMode == 'auto' and r.fallback) and true or false,
    }
  end

  local api = nil

  local function loadFromStorage()
    echoEnabled = store:get(M.STORAGE_KEYS.echo) ~= false

    local storedColors = store:get(M.STORAGE_KEYS.colors)
    local oc = (type(storedColors) == 'table') and storedColors.open or nil
    local kc = (type(storedColors) == 'table') and storedColors.keyed or nil
    colors = {
      open = M.isValidHexColor(oc) and oc:lower() or profile.defaultColors.open,
      keyed = M.isValidHexColor(kc) and kc:lower() or profile.defaultColors.keyed,
    }

    local storedDialect = store:get(M.STORAGE_KEYS.dialect)
    learnedRace = nil
    if type(storedDialect) == 'table' and storedDialect.mode == 'manual'
        and type(storedDialect.race) == 'string' and profile.raceToDialectKey[storedDialect.race] ~= nil then
      dialectMode = 'manual'
      manualRace = storedDialect.race
    else
      dialectMode = 'auto'
      manualRace = nil
    end

    -- Loads cached key from store when tag matches (zero KDF); otherwise starts
    -- background derivation and sets RAM key on completion. Never derives in getKey.
    kr:load(function() end)
  end

  loadFromStorage()
  if type(deps.subscribeCharacterChange) == 'function' then
    local u = deps.subscribeCharacterChange(function()
      if not disposed then api.reload() end
    end)
    if type(u) == 'function' then unsubscribe = u end
  end

  api = {}

  function api.hasPassphrase()
    return kr:hasPassphrase()
  end
  function api.passStateLabel()
    return messagesMod.translate(api.hasPassphrase() and 'status.passSet' or 'status.passUnset', {}, profile.locale) or ''
  end
  function api.getColors()
    return { open = colors.open, keyed = colors.keyed }
  end
  function api.getEcho() return echoEnabled end
  function api.getDialectMode() return dialectMode end
  function api.getRace()
    if dialectMode == 'manual' then return manualRace end
    return learnedRace
  end
  function api.getDialectId() return currentDialectInfo().dialectId end
  function api.getDialectKey() return currentDialectInfo().dialectKey end
  function api.getDialectName() return currentDialectInfo().dialectName end
  function api.getDialectInfo() return currentDialectInfo() end
  function api.getKey() return kr:getKey() end
  function api.getPassphrase() return kr:getPassphrase() end
  function api.isDerivingKey() return kr:isDeriving() end

  function api.setEcho(value)
    local prev = echoEnabled
    echoEnabled = (value == true)
    local ok = store:set(M.STORAGE_KEYS.echo, echoEnabled)
    local saved = (ok ~= false)
    if not saved then echoEnabled = prev end
    return echoEnabled, saved
  end

  function api.setPassphrase(value, onDone)
    if disposed or type(value) ~= 'string' or value == '' then
      if onDone then onDone(false, 'invalid passphrase') end
      return false
    end
    return kr:setPassphrase(value, onDone) == true
  end

  function api.resetPassphrase()
    kr:clear()
  end

  function api.setColor(scope, hex)
    if scope ~= 'open' and scope ~= 'keyed' then return false end
    if not M.isValidHexColor(hex) then return false end
    local prev = { open = colors.open, keyed = colors.keyed }
    local nextColors = { open = colors.open, keyed = colors.keyed }
    nextColors[scope] = hex:lower()
    colors = nextColors
    local ok = store:set(M.STORAGE_KEYS.colors, { open = colors.open, keyed = colors.keyed })
    if ok == false then
      colors = prev
      return false, 'save'
    end
    return true
  end

  function api.resetColors()
    local prev = { open = colors.open, keyed = colors.keyed }
    colors = { open = profile.defaultColors.open, keyed = profile.defaultColors.keyed }
    local ok = store:set(M.STORAGE_KEYS.colors, { open = colors.open, keyed = colors.keyed })
    if ok == false then
      colors = prev
      return false
    end
    return true
  end

  function api.setDialectManual(raceCode)
    if type(raceCode) ~= 'string' or profile.raceToDialectKey[raceCode] == nil then return { ok = false } end
    local prevMode, prevRace = dialectMode, manualRace
    dialectMode = 'manual'
    manualRace = raceCode
    local ok = store:set(M.STORAGE_KEYS.dialect, { mode = 'manual', race = raceCode })
    if ok == false then
      dialectMode, manualRace = prevMode, prevRace
      return { ok = false, reason = 'save' }
    end
    local info = currentDialectInfo()
    info.ok = true
    return info
  end

  function api.setDialectModeAuto()
    local prevMode, prevRace = dialectMode, manualRace
    dialectMode = 'auto'
    manualRace = nil
    local ok = store:set(M.STORAGE_KEYS.dialect, { mode = 'auto' })
    if ok == false then
      dialectMode, manualRace = prevMode, prevRace
    end
    local info = currentDialectInfo()
    info.saveFailed = (ok == false)
    return info
  end

  function api.setDialectRace(race)
    if type(race) == 'string' and profile.raceToDialectKey[race] ~= nil then
      learnedRace = race
    else
      learnedRace = nil
    end
    return currentDialectInfo()
  end

  function api.load(onDone)
    if disposed then
      if onDone then onDone(false, 'closed') end
      return false
    end
    local cached = kr:load(onDone)
    return cached
  end

  function api.reload()
    if disposed then return end
    if type(store.reloadFromDisk) == 'function' then pcall(function() store:reloadFromDisk() end) end
    loadFromStorage()
  end

  function api.dispose()
    if disposed then return end
    disposed = true
    if unsubscribe then pcall(unsubscribe); unsubscribe = nil end
    kr:close()
  end

  return api
end

return M
