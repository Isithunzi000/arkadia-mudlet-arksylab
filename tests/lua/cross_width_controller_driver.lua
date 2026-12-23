-- Cross-language driver for widthController vs unmodified www widthController.js.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local json = require("json_helper")
local wcMod = require("arksylab.adapter.widthController")
local h = require("test_helpers")

local function stripNull(v)
  if v == json.NULL then return nil end
  if type(v) == "table" then
    local out = {}
    for k, val in pairs(v) do
      local nv = stripNull(val)
      if nv ~= nil then out[k] = nv end
    end
    return out
  end
  return v
end

local function decodeHexJson(hexs)
  local raw = (hexs:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
  local v, err = json.decode(raw)
  assert(v ~= nil, err)
  return stripNull(v)
end

local function hexEncode(s)
  return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local function copyVal(v, seen)
  if type(v) ~= 'table' then return v end
  seen = seen or {}
  if seen[v] then return seen[v] end
  local out = {}
  seen[v] = out
  for k, val in pairs(v) do out[copyVal(k, seen)] = copyVal(val, seen) end
  return out
end

local function normNull(v)
  if v == nil then return json.NULL end
  return v
end

local function runScenario(d)
  local clock = h.makeClock()
  local trace, listeners = {}, {}
  local store = {}
  function store:get(k)
    if k ~= 'width' or d.initial == nil then return nil end
    return copyVal(d.initial)
  end
  function store:set(k, v)
    if k == 'width' then d.initial = copyVal(v) end
    local orig = v.originalWidth
    trace[#trace + 1] = { op = 'persist', key = k, mode = v.mode, originalWidth = normNull(orig) }
    return true
  end
  local ctrl = nil
  local deps = {
    store = store,
    clock = clock,
    sendQuiet = function(cmd)
      trace[#trace + 1] = { op = 'send-command', command = cmd }
      return true
    end,
    outputPrint = function(text)
      trace[#trace + 1] = { op = 'print', text = text }
    end,
    requestGmcp = function(pkg)
      trace[#trace + 1] = { op = 'gmcp-request', package = pkg }
      return true
    end,
    subscribeGmcpOptions = function(fn)
      listeners[fn] = true
      return function() listeners[fn] = nil end
    end,
  }
  ctrl = wcMod.createWidthController(deps)
  local snaps = {}
  for _, step in ipairs(d.steps) do
    local kind = step.kind
    if kind == 'start' then
      ctrl.start()
    elseif kind == 'emit' then
      local payload = step.payload
      for fn in pairs(listeners) do fn(copyVal(payload)) end
    elseif kind == 'advance' then
      clock.advance(step.ms or 0)
    elseif kind == 'command' then
      ctrl.command(step.action)
    elseif kind == 'destroy' then
      ctrl.destroy()
    else
      error('bad step kind ' .. tostring(kind))
    end
    local st = ctrl.getState()
    local lc = 0
    for _ in pairs(listeners) do lc = lc + 1 end
    snaps[#snaps + 1] = {
      mode = st.mode,
      originalWidth = normNull(st.originalWidth),
      lastKnownWidth = normNull(st.lastKnownWidth),
      pendingInternal = normNull(st.pendingInternal),
      pendingRead = st.pendingRead == true,
      timers = clock.activeCount(),
      listeners = lc,
    }
  end
  ctrl.destroy()
  return { trace = trace, snaps = snaps }
end

local fin = assert(io.open(inPath, "rb"))
local fout = assert(io.open(outPath, "wb"))
for line in fin:lines() do
  line = line:gsub("\r$", "")
  local op, hexs = line:match("^([^|]+)|(.*)$")
  local d = decodeHexJson(hexs)
  assert(op == "widthRun", "bad op " .. tostring(op))
  local res = runScenario(d)
  fout:write(hexEncode(json.encode(res)), "\n")
end
fin:close()
fout:close()
