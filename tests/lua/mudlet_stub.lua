-- Mudlet API stub for pure Lua 5.1 unit tests (test-only, never packed into releases).
-- Mirrors empirically verified Mudlet contracts used by this plugin family:
-- - permGroup returns boolean true (not an id); children use group name as parent.
-- - permRegexTrigger takes a table of patterns (1 string = single-line trigger).
-- - permAlias requires parent "" (parent 0 rejected with "parent '0' not found").
-- - exists(name, type) returns a number (0 when absent).
-- - registerAnonymousEventHandler callbacks receive (eventName, ...) and return an id.
local M = {}
local state

local function freshState(opts)
  opts = opts or {}
  return {
    nowMs = 0,
    nextId = 1,
    timers = {},       -- id -> {id, atMs, delayMs, fn, repeating}
    handlers = {},     -- id -> {id, event, fn}
    items = {},        -- id -> {id, kind, isGroup, name, parent, patterns, code}
    sends = {},        -- {cmd=..., show=...}
    gmcpSent = {},     -- {msg=..., what=...}
    echoes = {},
    cechoes = {},
    dechoes = {},
    home = opts.home or "/tmp/arksylab_stub_home",
    raiseGmcpError = false,
    bufferLine = "",
    selection = nil,
    lastColoredRange = nil,
    bufferOps = {},
    deleteLineCount = 0,
    downloads = {},
    installedPkgs = {},
    uninstalledPkgs = {},
    removedFiles = {},
    packageUninstallReturn = true,
    mudletVersionTooOld = false,
    geyserLabels = {},
  }
end

local function allocId()
  local id = state.nextId
  state.nextId = state.nextId + 1
  return id
end

local function findGroup(name, kind)
  for _, item in pairs(state.items) do
    if item.isGroup and item.name == name and item.kind == kind then
      return item
    end
  end
  return nil
end

local function runTimersUntil(targetMs)
  while true do
    local best
    for id, t in pairs(state.timers) do
      if t.atMs <= targetMs and (not best or t.atMs < best.atMs or (t.atMs == best.atMs and id < best.id)) then
        best = t
      end
    end
    if not best then break end
    if state.nowMs < best.atMs then state.nowMs = best.atMs end
    if best.repeating then
      best.atMs = best.atMs + math.max(1, best.delayMs)
    else
      state.timers[best.id] = nil
    end
    best.fn()
  end
  if state.nowMs < targetMs then state.nowMs = targetMs end
end

local function installGlobals()
  function _G.tempTimer(delaySec, fn, repeating)
    assert(type(delaySec) == "number" and delaySec >= 0, "tempTimer delay must be non-negative number")
    assert(type(fn) == "function", "tempTimer callback must be function")
    local id = allocId()
    local delayMs = math.floor(delaySec * 1000 + 0.5)
    state.timers[id] = {
      id = id, atMs = state.nowMs + delayMs, delayMs = delayMs,
      fn = fn, repeating = repeating == true,
    }
    return id
  end

  function _G.killTimer(id)
    if state.timers[id] then
      state.timers[id] = nil
      return true
    end
    return false
  end

  function _G.registerAnonymousEventHandler(eventName, fn)
    assert(type(eventName) == "string", "eventName must be string")
    assert(type(fn) == "function", "event handler must be function")
    local id = allocId()
    state.handlers[id] = { id = id, event = eventName, fn = fn }
    return id
  end

  function _G.killAnonymousEventHandler(id)
    if state.handlers[id] then
      state.handlers[id] = nil
      return true
    end
    return false
  end

  function _G.permGroup(name, groupType)
    assert(type(name) == "string" and name ~= "", "group name required")
    local kind = groupType or "trigger"
    local existing = findGroup(name, kind)
    if existing then return true end
    local id = allocId()
    state.items[id] = { id = id, kind = kind, isGroup = true, isTemporary = false, name = name, parent = "" }
    return true
  end

  function _G.permRegexTrigger(name, parent, patterns, code)
    parent = parent == nil and "" or parent
    if parent ~= "" and not findGroup(parent, "trigger") then
      return nil, "parent '" .. tostring(parent) .. "' not found"
    end
    if type(patterns) ~= "table" then return nil, "patterns must be a table" end
    local id = allocId()
    state.items[id] = {
      id = id, kind = "trigger", isGroup = false, isTemporary = false, name = name,
      parent = parent, patterns = patterns, code = code,
    }
    return id
  end

  function _G.permAlias(name, parent, regex, code)
    parent = parent == nil and "" or parent
    if parent ~= "" and not findGroup(parent, "alias") then
      return nil, "parent '" .. tostring(parent) .. "' not found"
    end
    local id = allocId()
    state.items[id] = {
      id = id, kind = "alias", isGroup = false, isTemporary = false, name = name,
      parent = parent, regex = regex, code = code,
    }
    return id
  end

  -- Mudlet 5.0.1 tempRegexTrigger / tempAlias return numeric ids and set item name to tostring(id).
  function _G.tempRegexTrigger(pattern, code, expiryCount)
    assert(type(pattern) == "string", "tempRegexTrigger pattern string required")
    assert(type(code) == "string" or type(code) == "function", "tempRegexTrigger code string/function required")
    if type(expiryCount) == "number" then assert(expiryCount >= 1, "expiry count >= 1") end
    local id = allocId()
    state.items[id] = {
      id = id, kind = "trigger", isGroup = false, isTemporary = true, name = tostring(id),
      parent = "", patterns = { pattern }, code = code, expiryCount = expiryCount,
    }
    return id
  end

  function _G.tempAlias(regex, code)
    assert(type(regex) == "string", "tempAlias regex string required")
    assert(type(code) == "string" or type(code) == "function", "tempAlias code string/function required")
    local id = allocId()
    state.items[id] = {
      id = id, kind = "alias", isGroup = false, isTemporary = true, name = tostring(id),
      parent = "", regex = regex, code = code,
    }
    return id
  end

  function _G.exists(name, itemType)
    local count = 0
    local keyStr = tostring(name)
    for _, item in pairs(state.items) do
      local typeOk = itemType == nil or item.kind == itemType
      if (item.name == keyStr or item.id == name) and typeOk then
        count = count + 1
      end
    end
    return count
  end

  -- Mudlet 5.0.1 killTrigger/killAlias kill only temporary items (permanent items are skipped).
  local function killTempItems(target, kind)
    local targetStr = tostring(target)
    local toRemove = {}
    for id, item in pairs(state.items) do
      if item.kind == kind and item.isTemporary == true
          and (item.name == targetStr or item.id == target) then
        table.insert(toRemove, id)
        if item.isGroup then
          for cid, child in pairs(state.items) do
            if child.parent == item.name and child.isTemporary == true then table.insert(toRemove, cid) end
          end
        end
      end
    end
    for _, id in ipairs(toRemove) do state.items[id] = nil end
    return #toRemove > 0
  end

  function _G.killTrigger(target)
    return killTempItems(target, "trigger")
  end

  function _G.killAlias(target)
    return killTempItems(target, "alias")
  end

  function _G.send(cmd, show)
    assert(type(cmd) == "string", "send cmd must be string")
    table.insert(state.sends, { cmd = cmd, show = show })
    return true
  end

  function _G.sendGMCP(msg, what)
    assert(type(msg) == "string", "sendGMCP msg must be string")
    if state.raiseGmcpError then
      error("GMCP disabled in stub", 2)
    end
    table.insert(state.gmcpSent, { msg = msg, what = what })
    return true
  end

  function _G.echo(...)
    table.insert(state.echoes, { ... })
  end

  function _G.cecho(...)
    table.insert(state.cechoes, { ... })
  end

  function _G.decho(...)
    table.insert(state.dechoes, { ... })
  end

  function _G.getMudletHomeDir()
    return state.home
  end

  -- UTF-16 code-unit length <-> byte offset helpers matching QString/TBuffer indices
  local function u16Len(str)
    local n = 0
    local i = 1
    local len = #str
    while i <= len do
      local b = string.byte(str, i)
      if b < 0x80 then i = i + 1
      elseif b < 0xE0 then i = i + 2
      elseif b < 0xF0 then i = i + 3
      else i = i + 4; n = n + 1 end
      n = n + 1
    end
    return n
  end

  local function bytePosForU16(str, targetU16)
    local u = 0
    local i = 1
    local len = #str
    while i <= len and u < targetU16 do
      local b = string.byte(str, i)
      if b < 0x80 then i = i + 1
      elseif b < 0xE0 then i = i + 2
      elseif b < 0xF0 then i = i + 3
      else i = i + 4; u = u + 1 end
      u = u + 1
    end
    return i - 1
  end

  function _G.selectSection(from, length)
    state.bufferOps[#state.bufferOps + 1] = { op = "selectSection", from = from, length = length }
    if type(from) ~= "number" or type(length) ~= "number" or from < 0 or length < 0 then
      return false
    end
    local totalU16 = u16Len(state.bufferLine)
    if from + length > totalU16 then
      return false
    end
    local bStart = bytePosForU16(state.bufferLine, from) + 1
    local bEnd = bytePosForU16(state.bufferLine, from + length)
    state.selection = { from = from, length = length, bStart = bStart, bEnd = bEnd }
    return true
  end

  function _G.replace(text)
    state.bufferOps[#state.bufferOps + 1] = { op = "replace", text = text }
    if type(text) ~= "string" or not state.selection then return false end
    local sel = state.selection
    state.bufferLine = state.bufferLine:sub(1, sel.bStart - 1) .. text .. state.bufferLine:sub(sel.bEnd + 1)
    return true
  end

  function _G.setFgColor(r, g, b)
    state.bufferOps[#state.bufferOps + 1] = { op = "setFgColor", r = r, g = g, b = b }
    assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "setFgColor expects numbers")
    if state.selection then
      state.lastColoredRange = {
        from = state.selection.from, length = state.selection.length,
        hex = string.format("#%02x%02x%02x", r, g, b), r = r, g = g, b = b,
      }
    end
    return true
  end

  function _G.deselect()
    state.bufferOps[#state.bufferOps + 1] = { op = "deselect" }
    state.selection = nil
    return true
  end

  function _G.deleteLine()
    state.deleteLineCount = state.deleteLineCount + 1
    state.bufferOps[#state.bufferOps + 1] = { op = "deleteLine" }
    return true
  end

  function _G.downloadFile(path, url)
    state.downloads[#state.downloads + 1] = { path = path, url = url }
    return true
  end

  function _G.uninstallPackage(name)
    state.uninstalledPkgs[#state.uninstalledPkgs + 1] = name
    if state.packageUninstallReturn == false then return nil end
    return true
  end

  function _G.installPackage(path)
    state.installedPkgs[#state.installedPkgs + 1] = path
    return true
  end

  function _G.mudletOlderThan(maj, min)
    return state.mudletVersionTooOld == true
  end

  function _G.json_to_value(str)
    local json = require("json_helper")
    local v = json.decode(str)
    return v
  end

  local Geyser = {}
  Geyser.Label = {}
  local LabelMethods = {}
  LabelMethods.__index = LabelMethods

  function LabelMethods:setColor(r, g, b, a)
    assert(self.deleted ~= true, 'setColor on deleted label')
    self.color = { r, g, b, a == nil and 255 or a }
    return self
  end

  function LabelMethods:echo(msg, color)
    assert(self.deleted ~= true, 'echo on deleted label')
    local useColor = color or self.fgColor
    self.message = msg
    self.echoLog[#self.echoLog + 1] = { text = msg, color = useColor, propFgColor = self.fgColor }
    return self
  end

  function LabelMethods:setClickCallback(fn)
    self.clickCallback = fn
    return self
  end

  function LabelMethods:click(ev)
    if self.clickCallback then self.clickCallback(ev) end
  end

  function LabelMethods:show() self.visible = true; return self end
  function LabelMethods:hide() self.visible = false; return self end
  function LabelMethods:move(x, y) self.x = x; self.y = y; return self end
  function LabelMethods:resize(w, h) self.width = w; self.height = h; return self end
  function LabelMethods:setStyleSheet(css) self.stylesheet = css; return self end

  function LabelMethods:delete()
    if self.deleted then return true end
    self.deleted = true
    self.visible = false
    if state.geyserLabels[self.name] == self then state.geyserLabels[self.name] = nil end
    return true
  end

  function Geyser.Label:new(opts)
    opts = opts or {}
    local name = opts.name
    assert(type(name) == 'string' and name ~= '', 'Geyser label name required')
    if state.geyserLabels[name] ~= nil then
      error("Geyser label name already exists: " .. name, 2)
    end
    local lbl = setmetatable({
      name = name, x = opts.x or 0, y = opts.y or 0,
      width = opts.width or 0, height = opts.height or 0,
      fgColor = opts.fgColor or 'white', message = opts.message or '',
      color = nil, visible = true, deleted = false, clickCallback = nil,
      echoLog = {},
    }, LabelMethods)
    state.geyserLabels[name] = lbl
    return lbl
  end

  _G.gmcp = nil
  _G.Geyser = Geyser
  _G.deleteLabel = function(name)
    local lbl = state.geyserLabels[name]
    if lbl then lbl:delete() return true end
    return false
  end

  _G.yajl = _G.yajl or {}
  _G.yajl.to_value = function(str) return _G.json_to_value(str) end
end

function M.setHome(h)
  state.home = tostring(h)
end

function M.setBufferLine(text)
  state.bufferLine = tostring(text)
  state.selection = nil
  state.lastColoredRange = nil
end

function M.clearBufferOps()
  for i = #state.bufferOps, 1, -1 do state.bufferOps[i] = nil end
end

function M.simulateDownload(path, content)
  local f = assert(io.open(path, "wb"), "cannot write simulated download: " .. tostring(path))
  f:write(content or "")
  f:close()
  M.fireEvent("sysDownloadDone", path)
end

function M.simulateDownloadError(path)
  M.fireEvent("sysDownloadError", "simulated download error", path or "")
end

function M.reset(opts)
  state = freshState(opts)
  installGlobals()
  return M
end

M.state = setmetatable({}, {
  __index = function(_, k) return state[k] end,
  __newindex = function(_, k, v) state[k] = v end,
})

function M.advanceMs(ms)
  assert(type(ms) == "number" and ms >= 0, "advanceMs expects non-negative number")
  runTimersUntil(state.nowMs + ms)
end

function M.advanceSec(sec)
  M.advanceMs(math.floor(sec * 1000 + 0.5))
end

function M.runUntilIdle(maxSteps)
  maxSteps = maxSteps or 100000
  local steps = 0
  while next(state.timers) ~= nil do
    steps = steps + 1
    if steps > maxSteps then error("timer queue did not drain within maxSteps", 2) end
    local minAt = nil
    for _, t in pairs(state.timers) do
      if not minAt or t.atMs < minAt then minAt = t.atMs end
    end
    if state.nowMs < minAt then state.nowMs = minAt end
    runTimersUntil(state.nowMs)
  end
end

function M.pendingTimerCount()
  local n = 0
  for _ in pairs(state.timers) do n = n + 1 end
  return n
end

function M.handlerCount()
  local n = 0
  for _ in pairs(state.handlers) do n = n + 1 end
  return n
end

function M.itemCount(kind)
  local n = 0
  for _, item in pairs(state.items) do
    if not kind or item.kind == kind then n = n + 1 end
  end
  return n
end

function M.findItem(name, kind)
  for _, item in pairs(state.items) do
    if item.name == name and (not kind or item.kind == kind) then
      return item
    end
  end
  return nil
end

function M.fireEvent(eventName, ...)
  local ids = {}
  for id, h in pairs(state.handlers) do
    if h.event == eventName then table.insert(ids, id) end
  end
  table.sort(ids)
  local snapshot = {}
  for _, id in ipairs(ids) do snapshot[#snapshot + 1] = state.handlers[id].fn end
  for _, fn in ipairs(snapshot) do
    fn(eventName, ...)
  end
end

M.reset()
return M
