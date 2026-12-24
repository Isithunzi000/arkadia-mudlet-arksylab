-- Regression tests for passphrase status UX and keyed refusal while key is deriving.
local cmdA = require("arksylab.adapter.commands")
local stMod = require("arksylab.adapter.state")
local keyringMod = require("arksylab.keyring")
local kdfMod = require("arksylab.kdf")
local coreSend = require("arksylab.sendcheck")
local sendMod = require("arksylab.adapter.send")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local KEY32 = string.rep(string.char(7), 32)

local function countExact(arr, value)
  local n = 0
  for _, v in ipairs(arr) do if v == value then n = n + 1 end end
  return n
end

local function makeCommandEnv(kdfMock)
  local store = h.makeMemStore()
  local kr = keyringMod.new({ store = store, kdf = kdfMock })
  local state = stMod.createCharacterState({ store = store, keyring = kr })
  local printed = {}
  local cs = cmdA.createCommandState(state, nil)
  local deps = {
    state = cs,
    outputPrint = function(line) printed[#printed + 1] = line end,
  }
  return { deps = deps, state = state, kr = kr, store = store, printed = printed }
end

return {
  { name = "kdf manager isBusy reflects active timer task lifecycle", fn = function()
    local timers = {}
    local kdf = kdfMod.new({
      native = nil,
      timers = { set = function(sec, fn) timers[#timers + 1] = fn return #timers end, kill = function() end },
      sliceOpts = { romixIters = 1, pbBlocks = 1 },
      params = { salt = "s", N = 16, r = 1, p = 1, dkLen = 32 },
    })
    h.eq(kdf:isBusy(), false)
    local done = false
    kdf:derive("pw", function(key) if key then done = true end end)
    h.eq(kdf:isBusy(), true)
    kdf:cancel()
    h.eq(kdf:isBusy(), false)
    kdf:derive("pw", function() end)
    h.eq(kdf:isBusy(), true)
    kdf:teardown()
    h.eq(kdf:isBusy(), false)
    h.eq(done, false)
  end },

  { name = "keyring isDeriving and state wrappers report key computation state", fn = function()
    local busy = false
    local savedCb = nil
    local kdfMock = {
      derive = function(self, pass, cb) savedCb = cb return true, "fallback_b" end,
      cancel = function() end,
      hasCsprng = function() return true end,
      isBusy = function() return busy end,
    }
    local env = makeCommandEnv(kdfMock)
    h.eq(env.state.getPassphrase(), nil)
    h.eq(env.state.isDerivingKey(), false)
    busy = true
    env.state.setPassphrase("HasloTestowe1", function() end)
    h.eq(env.state.getPassphrase(), "HasloTestowe1")
    h.eq(env.state.isDerivingKey(), true)
    savedCb(KEY32, nil)
    busy = false
    h.eq(env.state.isDerivingKey(), false)
    h.eq(env.state.getPassphrase(), "HasloTestowe1")
    env.state.dispose()
    h.eq(env.state.isDerivingKey(), false)
  end },

  { name = "pass command with synchronous KDF prints pass.set exactly once and never premature deriving notice", fn = function()
    local kdfMock = {
      derive = function(self, pass, cb) cb(KEY32) return true, "native" end,
      cancel = function() end,
      hasCsprng = function() return true end,
      isBusy = function() return false end,
    }
    local env = makeCommandEnv(kdfMock)
    cmdA.runPluginCommand("haslo SyncPass-1", env.deps)
    local setMsg = m.translate("pass.set", {}, "pl")
    local derivingMsg = m.translate("pass.deriving", {}, "pl")
    assert(setMsg and derivingMsg, "messages pass.set and pass.deriving exist")
    h.eq(countExact(env.printed, setMsg), 1, "pass.set printed exactly once")
    h.eq(countExact(env.printed, derivingMsg), 0, "no pending notice after synchronous derivation finished")

    -- Re-entering identical passphrase once key already cached also succeeds without extra KDF churn.
    cmdA.runPluginCommand("haslo SyncPass-1", env.deps)
    h.eq(countExact(env.printed, setMsg), 2, "idempotent same passphrase still confirms set")
  end },

  { name = "pass command with async KDF prints pending once per start, does not restart on same pass, confirms on completion", fn = function()
    local savedCb, deriveCalls = nil, 0
    local kdfMock = {
      derive = function(self, pass, cb) deriveCalls = deriveCalls + 1 savedCb = cb return true, "fallback_b" end,
      cancel = function() end,
      hasCsprng = function() return true end,
      isBusy = function() return savedCb ~= nil end,
    }
    local env = makeCommandEnv(kdfMock)
    local derivingMsg = m.translate("pass.deriving", {}, "pl")
    local setMsg = m.translate("pass.set", {}, "pl")
    local keyedDerivingMsg = m.translate("error.keyedDeriving", {}, "pl")
    assert(derivingMsg and setMsg and keyedDerivingMsg, "required pass messages present")

    cmdA.runPluginCommand("haslo WolneHaslo-77", env.deps)
    h.eq(deriveCalls, 1)
    h.eq(env.printed[#env.printed], derivingMsg)
    h.eq(countExact(env.printed, setMsg), 0, "no pass.set before key derived")

    -- Re-enter same passphrase during derivation must not restart derivation.
    cmdA.runPluginCommand("haslo WolneHaslo-77", env.deps)
    h.eq(deriveCalls, 1, "same passphrase during derivation does not restart KDF")
    h.eq(env.printed[#env.printed], derivingMsg)

    -- ash during derivation refuses with dedicated deriving message and never encodes/sends.
    local sent = {}
    local decision = sendMod.decideSend("powiedz testwtrakcie", "keyed", {
      profile = ark,
      hasPassphrase = function() return true end,
      isDerivingKey = function() return env.state.isDerivingKey() end,
      getKey = function() return env.state.getKey() end,
      getDialectId = function() return 0 end,
      sendQuiet = function(c) sent[#sent + 1] = c return true end,
    })
    h.eq(decision.kind, "refuse")
    h.eq(decision.message, keyedDerivingMsg)
    h.eq(#sent, 0)

    -- Completion from timer callback sets key and prints pass.set once.
    local cb = savedCb
    savedCb = nil
    cb(KEY32, nil)
    h.eq(env.state.getKey(), KEY32)
    h.eq(countExact(env.printed, setMsg), 1, "pass.set printed once on async completion")
    h.eq(env.printed[#env.printed], setMsg)
  end },

  { name = "pass command reports derive failure and invalid/empty pass without duplicate messages", fn = function()
    local savedCb = nil
    local kdfMock = {
      derive = function(self, pass, cb) savedCb = cb return true, "fallback_b" end,
      cancel = function() end,
      hasCsprng = function() return true end,
      isBusy = function() return savedCb ~= nil end,
    }
    local env = makeCommandEnv(kdfMock)
    local failMsg = m.translate("pass.deriveFailed", {}, "pl")
    local setMsg = m.translate("pass.set", {}, "pl")
    assert(failMsg, "pass.deriveFailed message exists")

    cmdA.runPluginCommand("haslo PassThatFails1", env.deps)
    local cb = savedCb
    cb(nil, "kdf task error")
    h.eq(env.printed[#env.printed], failMsg)
    h.eq(countExact(env.printed, setMsg), 0)

    -- Disposed state path: setPassphrase invokes onDone(false) and returns false; only one message printed.
    local nBefore = #env.printed
    env.state.dispose()
    cmdA.runPluginCommand("haslo AnotherPass2", env.deps)
    h.eq(#env.printed - nBefore, 1, "disposed failure prints exactly one message")
    h.eq(env.printed[#env.printed], failMsg)

    -- Empty pass prints usage and never starts derivation.
    cmdA.runPluginCommand("haslo", env.deps)
    assert(env.printed[#env.printed]:find("/arksylab haslo", 1, true), "usage printed for empty pass")
  end },

  { name = "sendcheck and decideSend keyed deriving refusal covers branches and fallback when dep missing", fn = function()
    local base = { profile = ark, carrier = "powiedz", text = "tresc", mode = "keyed", hasPassphrase = true }
    local c1 = coreSend.checkSend({ profile = ark, carrier = "powiedz", text = "t", mode = "keyed", hasPassphrase = true, keyDeriving = true })
    h.eq(c1.ok, false)
    h.eq(c1.code, coreSend.SEND_ERRORS.KEY_DERIVING)
    h.eq(coreSend.SEND_ERRORS.KEY_DERIVING, "KEY_DERIVING")

    local okOpen = coreSend.checkSend({ profile = ark, carrier = "powiedz", text = "t", mode = "open", hasPassphrase = false, keyDeriving = true })
    h.eq(okOpen.ok, true, "keyDeriving ignored for open mode")
    local okKeyed = coreSend.checkSend({ profile = ark, carrier = "powiedz", text = "t", mode = "keyed", hasPassphrase = true, keyDeriving = false })
    h.eq(okKeyed.ok, true)
    local okNil = coreSend.checkSend(base)
    h.eq(okNil.ok, true)

    -- When key disappears without deriving dep flag, fallback refusal still uses keyedNeedsPassphrase.
    local dFallback = sendMod.decideSend("powiedz test", "keyed", {
      profile = ark,
      hasPassphrase = function() return true end,
      getKey = function() return nil end,
      isDerivingKey = function() return false end,
      getDialectId = function() return 0 end,
    })
    h.eq(dFallback.kind, "refuse")
    h.eq(dFallback.message, m.translate("error.keyedNeedsPassphrase", {}, "pl"))

    local dNoDep = sendMod.decideSend("powiedz test", "keyed", {
      profile = ark,
      hasPassphrase = function() return true end,
      getKey = function() return nil end,
      getDialectId = function() return 0 end,
    })
    h.eq(dNoDep.kind, "refuse")
    h.eq(dNoDep.message, m.translate("error.keyedNeedsPassphrase", {}, "pl"))
  end },

  { name = "keyring setPassphrase on already cached same passphrase skips derivation and keeps key", fn = function()
    local deriveCalls = 0
    local kdfMock = {
      derive = function(self, pass, cb) deriveCalls = deriveCalls + 1 cb(KEY32) return true, "native" end,
      cancel = function() end,
      hasCsprng = function() return true end,
      isBusy = function() return false end,
    }
    local env = makeCommandEnv(kdfMock)
    env.kr:setPassphrase("TenSamHaslo")
    h.eq(deriveCalls, 1)
    env.kr:setPassphrase("TenSamHaslo", function(ok, why) h.eq(ok, true) end)
    h.eq(deriveCalls, 1, "same cached passphrase does not re-derive")
    env.kr:setPassphrase("TenSamHaslo")
    h.eq(deriveCalls, 1)
    h.eq(env.kr:getKey(), KEY32)
    env.state.dispose()
  end },
}
