local d = require("arksylab.adapter.dialectAuto")
local stMod = require("arksylab.adapter.state")
local cmdA = require("arksylab.adapter.commands")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local function makeEnv(initialRace, profileOverride)
  local store = h.makeMemStore()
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
  local env = { deps = deps, state = state, clock = clock, printed = printed, requests = requests }
  function env.emitInfo(payload) for _, fn in ipairs(h.shallowCopy(listeners)) do fn(payload) end end
  function env.listenerCount() return #listeners end
  return env
end

return {
  { name = "auto with known mirror race: immediate state, zero GMCP requests, timers or notices", fn = function()
    local env = makeEnv('elf')
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    h.eq(env.state.getDialectId(), 1)
    h.eq(env.state.getDialectMode(), 'auto')
    h.eq(#env.requests, 0)
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.printed, 0)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "lazy request without mirror resolves on char.info and clears timer silently", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    h.deepEq(env.requests, { 'char.info' })
    h.eq(env.clock.activeCount(), 1)
    env.emitInfo({ race = 'polelf' })
    h.eq(env.state.getDialectId(), 4)
    h.eq(env.state.getRace(), 'polelf')
    h.eq(env.clock.activeCount(), 0)
    h.eq(#env.printed, 0)
    env.clock.advance(10000)
    h.eq(#env.printed, 0)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "timeout without reply falls back to czlowiek (id 0) and exactly one dialect.fallback notice", fn = function()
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
    h.eq(#env.printed, 1)
    h.eq(env.printed[1], m.translate('dialect.fallback', { dialect = 'czlowiek' }, 'pl'))
    env.clock.advance(10000)
    h.eq(#env.printed, 1)
    ctrl.destroy()
    env.state.dispose()
  end },

  { name = "unknown race in GMCP with armed timer gives fallback; without timer ignored silently", fn = function()
    local env = makeEnv(nil)
    local ctrl = d.createDialectAutoController(env.deps)
    ctrl.start()
    env.emitInfo({ race = 'nieznana_rasa_testowa' })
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

  { name = "requestAuto uses mirror or sends fresh request; destroy detaches listener and timer", fn = function()
    local env = makeEnv('krasnolud')
    local ctrl = d.createDialectAutoController(env.deps)
    local info = ctrl.requestAuto()
    h.eq(env.state.getDialectMode(), 'auto')
    h.eq(env.state.getDialectId(), 3)
    h.eq(info.dialectId, 3)
    h.eq(#env.requests, 0)
    ctrl.destroy()
    h.eq(env.clock.activeCount(), 0)
    h.eq(env.listenerCount(), 0)
    env.state.dispose()

    local env2 = makeEnv(nil)
    local ctrl2 = d.createDialectAutoController(env2.deps)
    local info2 = ctrl2.requestAuto()
    h.eq(info2.dialectId, 0)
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
    h.eq(#env.printed, 1)
    ctrl.destroy()
    env.state.dispose()

    local env2 = makeEnv('elf')
    env2.deps.getMirrorRace = function() error('mirror broken') end
    local ctrl2 = d.createDialectAutoController(env2.deps)
    ctrl2.start()
    h.deepEq(env2.requests, { 'char.info' })
    ctrl2.destroy()
    env2.state.dispose()
  end },
}
