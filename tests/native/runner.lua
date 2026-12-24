-- Profile-level native test runner for official Mudlet 5.1.2 (pure ASCII).
-- Runs inside the profile, installs the .mpackage once via installPackage,
-- pre-seeds the updater throttle cache so the plugin never contacts the network,
-- logs sysLuaError and deleteLine, and executes file-delivered test chunks.

local root = [=[__ROOT__]=]
local packagePath = [=[__PACKAGE__]=]
local role = getProfileName():match("^Asyl(%u)$") or "X"
local charId = __CHAR_ID__
local charName = [=[__CHAR_NAME__]=]
local race = [=[__RACE__]=]

local startedLoad = false
local connected = false
local loginSentAt = 0
local readyWritten = false
local lastCmdId = ""
local completed = {}
local deleteCount = 0
local deletedSamples = {}

local function appendFile(path, text)
  local f = assert(io.open(path, "ab"))
  f:write(text)
  f:close()
end

local function writeAtomic(path, text)
  local tmp = path .. ".tmp"
  local f = assert(io.open(tmp, "wb"))
  f:write(text)
  f:close()
  os.remove(path)
  assert(os.rename(tmp, path))
end

local function toHex(s)
  s = tostring(s or "")
  if #s > 6000 then s = s:sub(1, 6000) .. "..." end
  return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local function finish(id, ok, detail)
  if completed[id] then return end
  completed[id] = true
  local status = ok and "OK" or "FAIL"
  local line = id .. " " .. status .. " " .. toHex(detail or "") .. "\n"
  appendFile(root .. "/" .. role .. ".done", line)
  appendFile(root .. "/runner-" .. role .. ".log", id .. " " .. status .. " " .. tostring(detail or ""):gsub("[\r\n]+", " "):sub(1, 300) .. "\n")
end

local function protected(id, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then finish(id, false, err) end
end

local function bufferLines()
  if type(getLines) ~= "function" then return {} end
  local last = type(getLastLineNumber) == "function" and getLastLineNumber() or 0
  if not last or last < 1 then return {} end
  local raw = getLines(0, last) or {}
  local out = {}
  for i, v in ipairs(raw) do out[i] = tostring(v) end
  return out
end

local function bufferText()
  return table.concat(bufferLines(), "\n")
end

local function delCount() return deleteCount end

local function waitFor(id, pred, timeoutSec, label, intervalSec)
  local startedAt = os.time()
  local step
  step = function()
    if completed[id] then return end
    protected(id, function()
      local okP, val = pcall(pred)
      if okP and val then
        finish(id, true, type(val) == "string" and val or "ok")
        return
      end
      if os.time() - startedAt > (timeoutSec or 30) then
        local f = io.open(root .. "/timeout-buffer-" .. role .. ".txt", "w")
        if f then f:write(bufferText()); f:close() end
        error("timeout waiting for: " .. tostring(label) .. (okP and "" or (" pred err: " .. tostring(val))))
      end
      tempTimer(intervalSec or 0.1, step)
    end)
  end
  step()
end

do
  local rawDelete = rawget(_G, "deleteLine")
  if type(rawDelete) == "function" then
    _G.deleteLine = function(...)
      deleteCount = deleteCount + 1
      if #deletedSamples < 100 then
        local ok, cur = pcall(getCurrentLine)
        deletedSamples[#deletedSamples + 1] = ok and tostring(cur or "") or ""
      end
      return rawDelete(...)
    end
  end
end

registerAnonymousEventHandler("sysLuaError", function(...)
  local parts = {}
  for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
  appendFile(root .. "/errors-" .. role .. ".log", table.concat(parts, " | "):gsub("[\r\n]+", " ") .. "\n")
end)

local function sendLogin()
  if not connected then return end
  local msg = string.format("asy-ctl login %s %d %s %s", role, charId, charName, race)
  send(msg, false)
  loginSentAt = os.time()
end

local function seedUpdaterCache()
  local home = getMudletHomeDir()
  local cachePath = home .. "/arkadia_mudlet_arksylab_update_cache.lua"
  local body = string.format('return { ["lastCheck"] = %d, ["knownLatest"] = "1.0.5" }\n', os.time())
  writeAtomic(cachePath, body)
end

local function pluginAlive()
  local g = rawget(_G, "arksylab")
  return type(g) == "table" and type(g.app) == "table" and g.app.isStarted() and not g.app.isDestroyed()
end

local function maybeReady()
  if readyWritten then return end
  if not (connected and pluginAlive()) then return end
  readyWritten = true
  local how = rawget(_G, "__asylInstalledByRunner") and "installed" or "restored"
  writeAtomic(root .. "/" .. role .. ".ready",
    getProfileName() .. " " .. tostring(getMudletVersion("string")) .. " " .. how .. "\n")
  appendFile(root .. "/runner-" .. role .. ".log", "READY " .. how .. " mudlet=" .. tostring(getMudletVersion("string")) .. "\n")
end

local function execute(id, body)
  local env = {
    done = function(ok, detail) finish(id, ok, detail) end,
    waitFor = function(pred, timeoutSec, label, intervalSec) waitFor(id, pred, timeoutSec, label, intervalSec) end,
    bufferText = bufferText,
    bufferLines = bufferLines,
    delCount = delCount,
    role = role,
    root = root,
    pkgPath = packagePath,
    charId = charId,
  }
  setmetatable(env, {
    __index = _G,
    __newindex = function(_, k, v) rawset(_G, k, v) end,
  })
  local chunk, lerr = loadstring(body, "native_test_chunk")
  if not chunk then
    finish(id, false, "load error: " .. tostring(lerr))
    return
  end
  setfenv(chunk, env)
  protected(id, chunk)
end

local function tick()
  local f = io.open(root .. "/" .. role .. ".command", "rb")
  if f then
    local content = f:read("*a") or ""
    f:close()
    local id, body = content:match("^(%S+)\n(.*)$")
    if id and id ~= lastCmdId then
      lastCmdId = id
      execute(id, body)
    end
  end
  tempTimer(0.1, tick)
end

registerAnonymousEventHandler("sysConnectionEvent", function()
  connected = true
  sendLogin()
end)

registerAnonymousEventHandler("sysDisconnectionEvent", function()
  connected = false
end)

registerAnonymousEventHandler("sysLoadEvent", function()
  if startedLoad then return end
  startedLoad = true
  tempTimer(0.3, function()
    local okS, errS = pcall(seedUpdaterCache)
    if not okS then
      appendFile(root .. "/errors-" .. role .. ".log", "seedUpdaterCache failed: " .. tostring(errS) .. "\n")
    end
    if not pluginAlive() then
      local okI, errI = installPackage(packagePath)
      appendFile(root .. "/runner-" .. role .. ".log", "installPackage=" .. tostring(okI) .. " " .. tostring(errI) .. "\n")
      rawset(_G, "__asylInstalledByRunner", true)
    end
    tempTimer(0.5, function()
      if connected then sendLogin() end
      local cf = io.open(root .. "/" .. role .. ".command", "rb")
      if cf then
        local c = cf:read("*a") or ""
        cf:close()
        local id = c:match("^(%S+)")
        if id then lastCmdId = id end
      end
      tick()
      local function readyPoll()
        if readyWritten then return end
        maybeReady()
        if not readyWritten then tempTimer(0.2, readyPoll) end
      end
      readyPoll()
    end)
  end)
end)
