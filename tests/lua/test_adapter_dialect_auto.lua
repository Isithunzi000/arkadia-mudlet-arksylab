local d = require("arksylab.adapter.dialectAuto")
local stMod = require("arksylab.adapter.state")
local cmdA = require("arksylab.adapter.commands")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local function makeEnv(initialRace, profileOverride, sharedStore)
  local store = sharedStore or h.makeMemStore()
  local state = stMod.createCharacterState({ store = store })
  local printed, requests = {}, {}
  local listeners = {}
  local clock = h.makeClock()
  local deps = {
    state = state, clock = clock, profile = profileOverride or ark,
    getMirrorRace = function() return initialRace end,
    requestGmcp = function(pkg) requests[#requests + 1] = pkg return true end,
    outputPrint = function(text) printed[#printed + 1] = text end,
    subscribeGmcpInfo = function(fn)
      listeners[#listeners + 1] = fn
      return function()
        for i, f in ipairs(listeners) do if f == fn then table.remove(listeners, i) break end end
      end
    end,
  }
  local env = { deps = deps, state = state, store = store, clock = clock, printed = printed, requests = requests }
  function env.emitInfo(payload) for _, fn in ipairs(h.shallowCopy(listeners)) do fn(payload) end end
  function env.listenerCount() return #listeners end
  return env
end

local function setMsg(name)
  return m.translate('dialect.set', { dialect = name }, 'pl')
end

local function fbMsg()
  return m.translate('dialect.fallback', { dialect = 'czlowiek' }, 'pl')
end

return {
  { name = "auto with known mirror race on start prints dialect.set once and later identical char.info stays silent", fn = function()
    local env = makeEnv('elf')
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    h.eq(env.state.getDialectId(), 1)
    h.eq(env.state.getDialectMode(), 'auto')
    h.eq(#env.requests, 0)
    h.eq(env.clock.activeCount(), 0)
    h.deepEq(env.printed, { setMsg('elf') })
    env.emitInfo({ race = 'elf' })
    h.eq(#env.printed, 1, 'same dialectId without timer must not print again')
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "start without mirror stays silent before reply; reply in timer window prints dialect.set even for czlowiek 0 to 0", fn = function()
    for _, case in ipairs({ { race = 'polelf', id = 4, name = 'polelf' }, { race = 'czlowiek', id = 0, name = 'czlowiek' } }) do
      local env = makeEnv(nil)
      local ctrl = d.createDialectAutoController(env.deps)
      ctrl.start()
      h.deepEq(env.requests, { 'char.info' })
      h.eq(env.clock.activeCount(), 1)
      h.eq(#env.printed, 0, 'no pending notice while timer armed')
      env.emitInfo({ race = case.race })
      h.eq(env.state.getDialectId(), case.id)
      h.eq(env.state.getRace(), case.race)
      h.eq(env.clock.activeCount(), 0)
      h.deepEq(env.printed, { setMsg(case.name) })
      env.clock.advance(10000)
      h.eq(#env.printed, 1)
      ctrl.destroy()
      env.state.dispose()
    end
  end },

  { name = "every failed auto attempt prints dialect.fallback again and late race prints only when dialectId changes", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    env.clock.advance(2999)
    h.eq(#env.printed, 0)
    env.clock.advance(1)
    h.eq(env.state.getDialectId(), 0)
    h.eq(env.state.getDialectName(), 'czlowiek')
    h.eq(env.state.getDialectKey(), 'human')
    h.eq(env.clock.activeCount(), 0)
    h.deepEq(env.printed, { fbMsg() })
    env.clock.advance(10000)
    h.eq(#env.printed, 1, 'one-shot timer never fires twice by itself')

    local retry = ctrl.requestAuto()
    h.eq(retry.dialectId, 0)
    h.eq(retry.pending, nil, 'requestAuto result has no pending field')
    h.eq(#env.printed, 1, 'manual retry is silent before outcome')
    env.clock.advance(3000)
    h.deepEq(env.printed, { fbMsg(), fbMsg() }, 'second failed attempt prints fallback again without fallbackWarned suppression')

    env.emitInfo({ race = 'nieznana_rasa_testowa' })
    env.emitInfo({ race = 'czlowiek' })
    h.eq(#env.printed, 2, 'without timer unknown or unchanged human race 0 to 0 stays silent')

    env.emitInfo({ race = 'elf' })
    h.eq(env.state.getDialectId(), 1)
    h.deepEq(env.printed, { fbMsg(), fbMsg(), setMsg('elf') }, 'late race changing dialectId announces dialect.set')
    env.emitInfo({ race = 'elf' })
    h.eq(#env.printed, 3)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "unknown race or non-table char.info with armed timer gives one fallback and clears timer", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    env.emitInfo('not-a-table')
    h.eq(env.state.getDialectId(), 0)
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.printed, 1)
    env.emitInfo({ race = 'inna_nieznana' })
    h.eq(#env.printed, 1)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "manual selection cancels pending timer and late GMCP race cannot override manual dialect", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    env.state.setDialectManual('elf')
    ctrl.cancelPending()
    h.eq(env.clock.activeCount(), 0)
    env.emitInfo({ race = 'gnom' })
    env.clock.advance(10000)
    h.eq(env.state.getDialectId(), 1)
    h.eq(env.state.getDialectMode(), 'manual')
    h.eq(#env.printed, 0)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "stored manual mode on start prints current dialect once (P2) and ignores later char.info races", fn = function()
    local shared = h.makeMemStore()
    local env1 = makeEnv(nil, nil, shared)
    env1.state.setDialectManual('elf')
    env1.state.dispose()

    local env = makeEnv('gnom', nil, shared)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    h.eq(env.state.getDialectMode(), 'manual')
    h.eq(env.state.getDialectId(), 1)
    h.eq(#env.requests, 0)
    h.eq(env.clock.activeCount(), 0)
    h.deepEq(env.printed, { setMsg('elf') })
    env.emitInfo({ race = 'gnom' })
    h.eq(env.state.getDialectId(), 1)
    h.eq(#env.printed, 1)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "requestAuto uses mirror with one dialect.set and no pending; after destroy silent; fresh request silent until reply", fn = function()
    local env = makeEnv('krasnolud')
    local ctrl = d.createDialectAutoController(env.deps)
    local info = ctrl.requestAuto()
    h.eq(env.state.getDialectMode(), 'auto')
    h.eq(env.state.getDialectId(), 3)
    h.eq(info.dialectId, 3)
    h.eq(info.dialectName, 'krasnolud')
    h.eq(info.pending, nil)
    h.deepEq(env.printed, { setMsg('krasnolud') })
    h.eq(#env.requests, 0)
    ctrl.destroy()
    h.eq(env.clock.activeCount(), 0)
    h.eq(env.listenerCount(), 0)
    local after = ctrl.requestAuto()
    h.eq(after.dialectId, 3)
    h.eq(#env.printed, 1, 'destroyed controller requestAuto never prints')
    env.state.dispose()

    local env2 = makeEnv(nil)
    local ctrl2 = d.createDialectAutoController(env2.deps)
    local info2 = ctrl2.requestAuto()
    h.eq(info2.dialectId, 0)
    h.eq(info2.pending, nil)
    h.eq(#env2.printed, 0)
    h.deepEq(env2.requests, { 'char.info' })
    h.eq(env2.clock.activeCount(), 1)
    ctrl2.destroy()
    h.eq(env2.clock.activeCount(), 0)
    h.eq(env2.listenerCount(), 0)
    env2.state.dispose()
  end },

  { name = "command composition: setDialectManual via commandState cancels auto timer", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    local cs = cmdA.createCommandState(env.state, ctrl)
    local r = cs.setDialectManual('elf')
    h.eq(r.ok, true)
    h.eq(env.clock.activeCount(), 0)
    env.emitInfo({ race = 'gnom' })
    h.eq(env.state.getDialectId(), 1)
    h.eq(#env.printed, 0)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "profile without gmcp charInfoSource or throwing mirror falls back safely without hanging", fn = function()
    local profNone = h.shallowCopy(ark)
    profNone.charInfoSource = { type = 'none' }
    local env = makeEnv(nil, profNone)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    h.eq(env.state.getDialectId(), 0)
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.requests, 0)
    h.deepEq(env.printed, { fbMsg() })
    ctrl.requestAuto()
    h.deepEq(env.printed, { fbMsg(), fbMsg() }, 'manual auto attempt on non-gmcp profile reports fallback again')
    ctrl.destroy()
    env.state.dispose()

    local env2 = makeEnv('elf')
    env2.deps.getMirrorRace = function() error('mirror broken') end
    local ctrl2 = d.createDialectAutoController(env2.deps)
    ctrl2.start()
    h.deepEq(env2.requests, { 'char.info' })
    h.eq(#env2.printed, 0)
    ctrl2.destroy()
    env2.state.dispose()
  end },
}
