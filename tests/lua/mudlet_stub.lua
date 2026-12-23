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
    state.items[id] = { id = id, kind = kind, isGroup = true, name = name, parent = "" }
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
      id = id, kind = "trigger", isGroup = false, name = name,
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
      id = id, kind = "alias", isGroup = false, name = name,
      parent = parent, regex = regex, code = code,
    }
    return id
  end

  function _G.exists(name, itemType)
    for _, item in pairs(state.items) do
      local typeOk = itemType == nil or item.kind == itemType
      if (item.name == name or item.id == name) and typeOk then
        return item.id
      end
    end
    return 0
  end

  local function killItemsByNameOrId(target, kind)
    local toRemove = {}
    for id, item in pairs(state.items) do
      if item.kind == kind and (item.name == target or item.id == target) then
        table.insert(toRemove, id)
        if item.isGroup then
          for cid, child in pairs(state.items) do
            if child.parent == item.name then table.insert(toRemove, cid) end
          end
        end
      end
    end
    for _, id in ipairs(toRemove) do state.items[id] = nil end
    return #toRemove > 0
  end

  function _G.killTrigger(target)
    return killItemsByNameOrId(target, "trigger")
  end

  function _G.killAlias(target)
    return killItemsByNameOrId(target, "alias")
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
