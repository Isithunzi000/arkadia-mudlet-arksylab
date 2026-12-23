local wcMod = require("arksylab.adapter.widthController")
local widthCore = require("arksylab.width")
local m = require("arksylab.messages")
local h = require("test_helpers")

local function copyVal(v, seen)
  if type(v) ~= 'table' then return v end
  seen = seen or {}
  if seen[v] then return seen[v] end
  local out = {}
  seen[v] = out
  for k, val in pairs(v) do out[copyVal(k, seen)] = copyVal(val, seen) end
  return out
end

local function makeEnv(initial, opts)
  opts = opts or {}
  local storage = {}
  for k, v in pairs(initial or {}) do storage[k] = copyVal(v) end
  local trace, printed, sent, gmcpRequests = {}, {}, {}, {}
  local listeners = {}
  local clock = h.makeClock()
  local store = {}
  function store:get(k)
    local v = storage[k]
    if v == nil then return nil end
    return copyVal(v)
  end
  function store:set(k, v)
    storage[k] = copyVal(v)
    trace[#trace + 1] = { op = 'persist', key = k, value = copyVal(v) }
    return true
  end
  local deps = {
    store = store,
    clock = clock,
    sendQuiet = function(cmd)
      trace[#trace + 1] = { op = 'send-command', command = cmd }
      sent[#sent + 1] = cmd
      return true
    end,
    outputPrint = function(text)
      trace[#trace + 1] = { op = 'print', text = text }
      printed[#printed + 1] = text
    end,
    requestGmcp = function(pkg)
      gmcpRequests[#gmcpRequests + 1] = pkg
      trace[#trace + 1] = { op = 'gmcp-request', package = pkg }
      if opts.bridgeThrows then error('gmcp bridge unavailable') end
      if opts.bridgeReturnsFalse then return false end
      return true
    end,
    subscribeGmcpOptions = function(fn)
      listeners[fn] = true
      return function() listeners[fn] = nil end
    end,
  }
  if opts.noRequestGmcp then deps.requestGmcp = nil end
  if opts.noSubscribe then deps.subscribeGmcpOptions = nil end
  local env = {
    deps = deps, trace = trace, printed = printed, sent = sent,
    gmcpRequests = gmcpRequests, clock = clock, storage = storage,
  }
  function env.listenerCount()
    local n = 0
    for _ in pairs(listeners) do n = n + 1 end
    return n
  end
  function env.emitOptions(payload)
    for fn in pairs(listeners) do fn(copyVal(payload)) end
  end
  return env
end

local function countOp(env, op)
  local n = 0
  for _, e in ipairs(env.trace) do if e.op == op then n = n + 1 end end
  return n
end

local function indexOfOp(env, op)
  for i, e in ipairs(env.trace) do if e.op == op then return i end end
  return nil
end

local function lastPrint(env)
  return env.printed[#env.printed]
end

local function readFailedText()
  return m.translate('width.readFailed', { cmd = '/arksylab', sub = 'szerokosc' }, 'pl') .. ' '
    .. m.translate('width.wrapWarn', {}, 'pl')
end

return {
  { name = "start in auto: one char.options GMCP request, read timer armed, idempotent start", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    assert(type(ctrl) == 'table', 'createWidthController must return controller table')
    ctrl.start()
    h.eq(#env.gmcpRequests, 1)
    h.eq(env.gmcpRequests[1], 'char.options')
    h.eq(env.clock.activeCount(), 1)
    h.eq(env.listenerCount(), 1)
    ctrl.start()
    h.eq(#env.gmcpRequests, 1, 'idempotent start')
    h.eq(env.listenerCount(), 1)
    h.eq(ctrl.getState().mode, 'auto')
    ctrl.destroy()
  end },

  { name = "auto baseline persists original BEFORE send-command and own echo clears timers silently", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 80, autocorrect = 1 })
    local iPersist = indexOfOp(env, 'persist')
    local iSend = indexOfOp(env, 'send-command')
    assert(iPersist ~= nil and iSend ~= nil and iSend > iPersist, 'persist must precede send-command')
    local p = env.trace[iPersist]
    h.eq(p.key, 'width')
    h.eq(p.value.mode, 'auto')
    h.eq(p.value.originalWidth, 80)
    h.eq(#env.sent, 1)
    h.eq(env.sent[1], 'opcje szerokosc 0')
    h.eq(env.clock.activeCount(), 1)
    h.eq(ctrl.getState().originalWidth, 80)
    local beforePrints = #env.printed
    env.emitOptions({ screen_width = 0 })
    h.eq(ctrl.getState().pendingInternal, nil)
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.printed, beforePrints)
    -- partial merge inspection cache without screen_width keeps known width and does not emit width effects
    local lenBefore = #env.trace
    ctrl.handleGmcpPackage('char.options', { autocorrect = 0 })
    h.eq(#env.trace, lenBefore)
    h.eq(ctrl.getMergedOptions().screen_width, 0)
    h.eq(ctrl.getMergedOptions().autocorrect, 0)
    ctrl.destroy()
  end },

  { name = "read timeout retries GMCP exactly once at 2000ms then readFailed with wrapWarn at 4000ms and zero sends", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    h.eq(#env.gmcpRequests, 1)
    env.clock.advance(1999)
    h.eq(#env.gmcpRequests, 1)
    env.clock.advance(1)
    h.eq(#env.gmcpRequests, 2)
    h.eq(env.clock.activeCount(), 1)
    env.clock.advance(2000)
    h.eq(#env.gmcpRequests, 2)
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.sent, 0)
    h.eq(lastPrint(env), readFailedText())
    ctrl.destroy()
  end },

  { name = "unavailable, throwing or false-returning GMCP bridge fails safely to readFailed without exceptions", fn = function()
    for _, opts in ipairs({ { noRequestGmcp = true }, { bridgeThrows = true }, { bridgeReturnsFalse = true } }) do
      local env = makeEnv({}, opts)
      local ctrl = wcMod.createWidthController(env.deps)
      ctrl.start()
      local ok = pcall(function() env.clock.advance(4500) end)
      assert(ok, 'timer run must not throw when GMCP bridge unavailable')
      h.eq(#env.sent, 0)
      h.eq(lastPrint(env), readFailedText())
      ctrl.destroy()
    end
  end },

  { name = "originalWidth never overwritten by later 0 and persist emitted only on durable change", fn = function()
    local env = makeEnv({ width = { mode = 'auto', originalWidth = 120 } })
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 0 })
    h.eq(ctrl.getState().originalWidth, 120)
    h.eq(countOp(env, 'persist'), 0)
    h.eq(#env.sent, 0)
    assert(lastPrint(env):find('120', 1, true) ~= nil)
    ctrl.destroy()
  end },

  { name = "external manual width change is not reverted, warns once and repeat value is silent", fn = function()
    local env = makeEnv({ width = { mode = 'auto', originalWidth = 100 } })
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 0 })
    local before = #env.printed
    env.emitOptions({ screen_width = 150 })
    h.eq(ctrl.getState().externalOverride, true)
    h.eq(ctrl.getState().lastKnownWidth, 150)
    h.eq(#env.printed, before + 1)
    assert(lastPrint(env):find('150', 1, true) ~= nil)
    assert(lastPrint(env):find('Ostrze', 1, true) ~= nil)
    local after = #env.printed
    env.emitOptions({ screen_width = 150 })
    h.eq(#env.printed, after)
    h.eq(countOp(env, 'send-command'), 0)
    ctrl.destroy()
  end },

  { name = "reset persists mode off and clears originalWidth BEFORE restore; reset without original sends nothing", fn = function()
    local env = makeEnv({ width = { mode = 'auto', originalWidth = 90 } })
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 0 })
    for i = #env.trace, 1, -1 do env.trace[i] = nil end
    ctrl.command('reset')
    h.eq(env.trace[1].op, 'persist')
    local iSend = indexOfOp(env, 'send-command')
    assert(iSend ~= nil and iSend > 1, 'restore send after persist')
    h.eq(env.trace[1].key, 'width')
    h.eq(env.trace[1].value.mode, 'off')
    h.eq(env.trace[1].value.originalWidth, nil)
    h.eq(env.storage.width.mode, 'off')
    h.eq(env.storage.width.originalWidth, nil)
    h.eq(env.sent[#env.sent], 'opcje szerokosc 90')
    assert(lastPrint(env):find('90', 1, true) ~= nil)
    h.eq(ctrl.getState().mode, 'off')
    local before = #env.printed
    env.emitOptions({ screen_width = 40 })
    h.eq(#env.printed, before)
    ctrl.destroy()

    local env2 = makeEnv({ width = { mode = 'auto', originalWidth = nil } })
    local ctrl2 = wcMod.createWidthController(env2.deps)
    ctrl2.start()
    local sentBefore = #env2.sent
    ctrl2.command('reset')
    h.eq(#env2.sent, sentBefore)
    assert(lastPrint(env2):sub(1, #'Brak zapisanego oryginalu szerokosci.') == 'Brak zapisanego oryginalu szerokosci.')
    h.eq(ctrl2.getState().mode, 'off')
    ctrl2.destroy()
  end },

  { name = "mode off loaded from store does not send game width commands and warns once on non-zero", fn = function()
    local env = makeEnv({ width = { mode = 'off', originalWidth = nil } })
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 100 })
    h.eq(#env.sent, 0)
    local found = false
    for _, p in ipairs(env.printed) do if p:find('Ostrze', 1, true) then found = true end end
    assert(found, 'expected wrap warning in off mode')
    ctrl.destroy()
  end },

  { name = "partial without screen_width, arrays, negative/float widths and foreign GMCP packages are ignored", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 0 })
    for i = #env.trace, 1, -1 do env.trace[i] = nil end
    env.emitOptions({ autocorrect = 0 })
    env.emitOptions({ screen_width = { 0, 40 } })
    env.emitOptions({ screen_width = -5 })
    env.emitOptions({ screen_width = 80.5 })
    env.emitOptions(nil)
    env.emitOptions('tekst')
    h.eq(#env.trace, 0, 'invalid width payloads must produce zero side effects')
    -- package filter: Char.Options.Info and Char.Info are NOT current char.options values
    h.eq(ctrl.handleGmcpPackage('Char.Options.Info', { screen_width = 77 }), false)
    h.eq(ctrl.handleGmcpPackage('char.options.info', { screen_width = 77 }), false)
    h.eq(ctrl.handleGmcpPackage('Char.Info', { screen_width = 77 }), false)
    h.eq(ctrl.handleGmcpPackage('Char.Options', { screen_width = 120 }), true)
    h.eq(ctrl.getState().lastKnownWidth, 120)
    ctrl.destroy()
  end },

  { name = "command status renders filled params and auto re-enables auto mode", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    ctrl.command('status')
    assert(lastPrint(env):sub(1, #'Szerokosc ekranu - tryb:') == 'Szerokosc ekranu - tryb:')
    assert(not lastPrint(env):match('{%a+}'), 'status has unfilled placeholder')
    ctrl.command('auto')
    h.eq(ctrl.getState().mode, 'auto')
    ctrl.destroy()
  end },

  { name = "two-arg subscribed callback package filter and profile without widthControl degrade safely", fn = function()
    local env = makeEnv()
    local captured = nil
    env.deps.subscribeGmcpOptions = function(fn) captured = fn return function() captured = nil end end
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    ctrl.command('reset') -- clears pending read, mode off
    for i = #env.trace, 1, -1 do env.trace[i] = nil end
    captured('Char.Options.Info', { screen_width = 60 })
    h.eq(#env.trace, 0, 'two-arg subscription filters non char.options package')
    ctrl.destroy()
    h.eq(captured, nil)

    local env2 = makeEnv()
    env2.deps.profile = { locale = 'pl', command = '/arksylab', widthControl = nil }
    local ctrl2 = wcMod.createWidthController(env2.deps)
    local ok = pcall(function()
      ctrl2.start()
      ctrl2.command('status')
      ctrl2.command('auto')
      ctrl2.command('reset')
      ctrl2.handleGmcpPackage('char.options', { screen_width = 80 })
      ctrl2.destroy()
    end)
    assert(ok, 'profile without widthControl must not throw')
    h.eq(env2.gmcpRequests and #env2.gmcpRequests or 0, 0)
    assert(lastPrint(env2):find('width', 1, true) == nil or type(lastPrint(env2)) == 'string')
  end },

  { name = "destroy clears timers, unsubscribes, ignores late events and is idempotent", fn = function()
    local env = makeEnv()
    local ctrl = wcMod.createWidthController(env.deps)
    ctrl.start()
    env.emitOptions({ screen_width = 80 })
    assert(env.clock.activeCount() > 0)
    h.eq(env.listenerCount(), 1)
    ctrl.destroy()
    h.eq(env.clock.activeCount(), 0)
    h.eq(env.listenerCount(), 0)
    local len = #env.trace
    assert(pcall(function()
      env.emitOptions({ screen_width = 50 })
      ctrl.handleGmcpPackage('char.options', { screen_width = 50 })
      env.clock.advance(10000)
      ctrl.command('auto')
      ctrl.start()
      ctrl.destroy()
    end))
    h.eq(#env.trace, len)
  end },
}
