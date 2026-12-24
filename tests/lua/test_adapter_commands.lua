local cmdA = require("arksylab.adapter.commands")
local dialectAutoMod = require("arksylab.adapter.dialectAuto")
local stMod = require("arksylab.adapter.state")
local keyringMod = require("arksylab.keyring")
local w = require("arksylab.width")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local function clearArr(a) for i = #a, 1, -1 do a[i] = nil end end

local function makeEnv()
  local store = h.makeMemStore()
  local kr = keyringMod.new({ store = store, kdf = { derive = function(self, pass, cb) cb(string.rep(string.char(1), 32)) return true, 'native' end, cancel = function() end, hasCsprng = function() return true end, isBusy = function() return false end } })
  local state = stMod.createCharacterState({ store = store, keyring = kr })
  local printed, openCalls, widthCalls, cancelCalls = {}, {}, {}, {}
  local colorsChangedCalls, autoCalls = 0, 0
  local dialectAuto = {
    cancelPending = function() cancelCalls[#cancelCalls + 1] = 1 end,
    requestAuto = function()
      autoCalls = autoCalls + 1
      state.setDialectRace('gnom')
      state.setDialectModeAuto()
      return { dialectId = state.getDialectId(), dialectName = state.getDialectName() }
    end,
  }
  local commandState = cmdA.createCommandState(state, dialectAuto)
  local deps = {
    outputPrint = function(line)
      assert(type(line) == 'string')
      assert(not line:find('\n', 1, true), 'outputPrint called per single line')
      printed[#printed + 1] = line
    end,
    state = commandState,
    openColors = function(scope) openCalls[#openCalls + 1] = (scope == nil) and 'NO_ARG' or scope end,
    colorsChanged = function() colorsChangedCalls = colorsChangedCalls + 1 end,
    onDialectAuto = function() return dialectAuto.requestAuto() end,
    widthCommand = function(action) widthCalls[#widthCalls + 1] = action end,
    getDialectStatusLabel = function() return cmdA.formatDialectStatusLabel(state) end,
  }
  local env = {
    state = commandState, rawState = state, dialectAuto = dialectAuto, deps = deps, store = store,
    printed = printed, openCalls = openCalls, widthCalls = widthCalls, cancelCalls = cancelCalls,
  }
  function env.colorsChangedCount() return colorsChangedCalls end
  function env.autoCount() return autoCalls end
  return env
end

local function assertCleanOutput(printed, forbidden)
  for _, line in ipairs(printed) do
    h.assertAsciiText(line, 'plugin output line')
    assert(not line:match('{%a+}'), 'unfilled placeholder: ' .. line)
    assert(not line:find('undefined', 1, true) and not line:find('NaN', 1, true))
    for _, bad in ipairs(forbidden or {}) do
      assert(not line:find(bad, 1, true), 'secret leaked: ' .. line)
    end
  end
end

return {
  { name = "local command handler eats only whole /arksylab token and never sends to game", fn = function()
    local s = makeEnv()
    local hFn = cmdA.createArkSylabCommandHandler(s.deps)
    for _, c in ipairs({ 'powiedz cos', '/arksylabx status', '/arksz status', 'as powiedz test', '' }) do
      h.eq(hFn(c), false, c)
    end
    for _, c in ipairs({ '/arksylab status', '  /ARKSYLAB pomoc ', '/arksylab', ' /arksylab haslo sekret' }) do
      h.eq(hFn(c), true, c)
    end
    assertCleanOutput(s.printed, { 'sekret' })
  end },

  { name = "haslo/pass sets and resets per-character store and never prints passphrase value", fn = function()
    local s = makeEnv()
    cmdA.runPluginCommand('haslo Tajne-Haslo_987', s.deps)
    h.eq(s.rawState.hasPassphrase(), true)
    h.eq(s.store:get('passphrase'), 'Tajne-Haslo_987')
    h.eq(s.printed[#s.printed], m.translate('pass.set', {}, 'pl'))

    cmdA.runPluginCommand('pass drugie haslo zlozone', s.deps)
    h.eq(s.store:get('passphrase'), 'drugie haslo zlozone')
    cmdA.runPluginCommand('pass', s.deps)
    h.eq(s.store:get('passphrase'), 'drugie haslo zlozone')

    cmdA.runPluginCommand('haslo reset', s.deps)
    h.eq(s.rawState.hasPassphrase(), false)
    h.eq(s.printed[#s.printed], m.translate('pass.reset', {}, 'pl'))

    local hFn = cmdA.createArkSylabCommandHandler(s.deps)
    hFn('/arksylab haslo jeszczeInneHaslo')
    h.eq(s.rawState.hasPassphrase(), true)
    s.rawState.resetPassphrase()
    assertCleanOutput(s.printed, { 'Tajne-Haslo_987', 'drugie haslo zlozone', 'jeszczeInneHaslo' })
  end },

  { name = "dialect: manual selection cancels auto timer, invalid does not cancel, auto calls requestAuto", fn = function()
    local s = makeEnv()
    local hFn = cmdA.createArkSylabCommandHandler(s.deps)
    hFn('/arksylab dialekt elf')
    h.eq(s.rawState.getDialectMode(), 'manual')
    h.eq(s.rawState.getDialectId(), 1)
    h.eq(#s.cancelCalls, 1)
    h.eq(s.printed[#s.printed], m.translate('dialect.set', { dialect = 'elf' }, 'pl'))

    hFn('/arksylab dialekt Gnom')
    h.eq(s.rawState.getDialectId(), 2)
    h.eq(#s.cancelCalls, 2)

    hFn('/arksylab dialekt smok')
    h.eq(#s.cancelCalls, 2)
    h.eq(s.printed[#s.printed], m.translate('error.unknownDialect', { valid = 'auto, czlowiek, elf, polelf, ogr, gnom, krasnolud, halfling, mutant' }, 'pl'))

    local countBeforeAuto = #s.printed
    hFn('/arksylab dialekt')
    h.eq(s.autoCount(), 1)
    h.eq(s.rawState.getDialectMode(), 'auto')
    h.eq(s.rawState.getRace(), 'gnom')
    h.eq(#s.printed, countBeforeAuto, 'auto branch does not print by itself')

    hFn('/arksylab dialect auto')
    h.eq(s.autoCount(), 2)
    h.eq(#s.printed, countBeforeAuto)
    assertCleanOutput(s.printed)
  end },

  { name = "colors: list opens picker window without arg, picker scope, hex set/reset and errors", fn = function()
    local s = makeEnv()
    cmdA.runPluginCommand('kolory', s.deps)
    h.deepEq(s.openCalls, { 'NO_ARG' })
    h.eq(s.printed[#s.printed], m.translate('colors.list', { open = '#35c4ff', keyed = '#b48cff' }, 'pl'))
    clearArr(s.printed)

    for _, pair in ipairs({ { 'otwarte', 'open' }, { 'open', 'open' }, { 'haslowe', 'keyed' }, { 'keyed', 'keyed' } }) do
      cmdA.runPluginCommand('kolory ' .. pair[1], s.deps)
      h.eq(s.openCalls[#s.openCalls], pair[2])
    end
    h.eq(#s.printed, 0)

    cmdA.runPluginCommand('kolory otwarte #A1B2C3', s.deps)
    h.eq(s.rawState.getColors().open, '#a1b2c3')
    h.eq(s.printed[#s.printed], m.translate('colors.set', { which = 'open', color = '#a1b2c3' }, 'pl'))
    h.eq(s.colorsChangedCount(), 1)

    cmdA.runPluginCommand('kolory reset', s.deps)
    h.deepEq(s.rawState.getColors(), { open = '#35c4ff', keyed = '#b48cff' })
    h.eq(s.printed[#s.printed], m.translate('colors.reset', {}, 'pl'))
    h.eq(s.colorsChangedCount(), 2)

    cmdA.runPluginCommand('kolory zlyzakres', s.deps)
    h.eq(s.printed[#s.printed], m.translate('error.unknownColorName', { which = 'zlyzakres', valid = 'open, keyed, otwarte, haslowe, reset' }, 'pl'))
    cmdA.runPluginCommand('colors open #12', s.deps)
    h.eq(s.printed[#s.printed], m.translate('error.badColorHex', { color = '#12' }, 'pl'))
    cmdA.runPluginCommand('kolory open zzzzzz', s.deps)
    h.eq(s.printed[#s.printed], 'Nieprawidlowy kolor zzzzzz; oczekiwano #rrggbb.')
    assertCleanOutput(s.printed)
  end },

  { name = "szerokosc: delegates status/auto/reset and on error (including word status) prints help block", fn = function()
    local s = makeEnv()
    cmdA.runPluginCommand('szerokosc', s.deps)
    cmdA.runPluginCommand('width auto', s.deps)
    cmdA.runPluginCommand('szerokosc reset', s.deps)
    h.deepEq(s.widthCalls, { 'status', 'auto', 'reset' })
    h.eq(#s.printed, 0)

    cmdA.runPluginCommand('szerokosc status', s.deps)
    local expLines = {}
    for l in (w.buildWidthHelpBlock(ark, 'pl') .. '\n'):gmatch('(.-)\n') do expLines[#expLines + 1] = l end
    h.deepEq(s.printed, expLines)
    h.eq(#s.widthCalls, 3)
    assertCleanOutput(s.printed)
  end },

  { name = "status with (auto) label, help line by line, unknown and empty give help.short; echo command works", fn = function()
    local s = makeEnv()
    s.rawState.setPassphrase('HasloDoTestuStatusu')
    s.rawState.setDialectRace('gnom')
    h.eq(cmdA.formatDialectStatusLabel(s.rawState), 'gnom (auto)')
    cmdA.runPluginCommand('status', s.deps)
    h.eq(s.printed[1], m.translate('status.line', { passState = 'ustawione', dialect = 'gnom (auto)', open = '#35c4ff', keyed = '#b48cff' }, 'pl'))
    h.deepEq(s.widthCalls, { 'status' })

    s.rawState.setDialectManual('elf')
    h.eq(cmdA.formatDialectStatusLabel(s.rawState), 'elf')

    local helpLines = {}
    for l in (w.buildHelp(ark, 'pl') .. '\n' .. m.translate('help.mudletExtra', {}, 'pl') .. '\n'):gmatch('(.-)\n') do helpLines[#helpLines + 1] = l end
    clearArr(s.printed)
    cmdA.runPluginCommand('pomoc', s.deps)
    h.deepEq(s.printed, helpLines)
    clearArr(s.printed)
    cmdA.runPluginCommand('help', s.deps)
    h.deepEq(s.printed, helpLines)

    clearArr(s.printed)
    cmdA.runPluginCommand('nieistniejace', s.deps)
    cmdA.runPluginCommand('', s.deps)
    h.deepEq({ s.printed[1], s.printed[2] }, { m.translate('help.short', {}, 'pl'), m.translate('help.short', {}, 'pl') })

    clearArr(s.printed)
    cmdA.runPluginCommand('echo on', s.deps)
    h.eq(s.rawState.getEcho(), true)
    h.eq(s.printed[1], m.translate('echo.status', { state = 'on' }, 'pl'))
    cmdA.runPluginCommand('echo zle', s.deps)
    h.eq(s.printed[2], m.translate('error.unknownEchoArg', { token = 'zle' }, 'pl'))
    assertCleanOutput(s.printed, { 'HasloDoTestuStatusu' })
  end },

  { name = "internal exception is caught and prints fixed ASCII error message while eating command", fn = function()
    local s = makeEnv()
    local deps = setmetatable({}, { __index = function(_, k) if k == 'state' then error('boom') end return s.deps[k] end })
    local hFn = cmdA.createArkSylabCommandHandler(deps)
    h.eq(hFn('/arksylab status'), true)
    h.deepEq(s.printed, { 'Blad komendy ArkSylab.' })
    h.eq(hFn('powiedz normalnie'), false)
    assertCleanOutput(s.printed)
  end },

  { name = "all plugin outputs are pure ASCII without diacritics (game encoding rule)", fn = function()
    local s = makeEnv()
    for _, cmd in ipairs({
      '/arksylab haslo', '/arksylab haslo abc', '/arksylab haslo reset', '/arksylab dialekt',
      '/arksylab dialekt pluto', '/arksylab dialekt elf', '/arksylab kolory', '/arksylab kolory zle',
      '/arksylab kolory open #12', '/arksylab szerokosc status', '/arksylab echo x', '/arksylab status',
      '/arksylab pomoc', '/arksylab blabla',
    }) do
      cmdA.createArkSylabCommandHandler(s.deps)(cmd)
    end
    assert(#s.printed >= 15)
    assertCleanOutput(s.printed, { 'abc' })
  end },
  { name = "dialekt auto with real dialectAuto controller prints single dialect.set on known mirror and fallback after timeout", fn = function()
    local store = h.makeMemStore()
    local state = stMod.createCharacterState({ store = store })
    local clock = h.makeClock()
    local printed = {}
    local depsCtrl = {
      state = state, clock = clock, profile = ark,
      getMirrorRace = function() return 'krasnolud' end,
      requestGmcp = function() return true end,
      outputPrint = function(line) printed[#printed + 1] = line end,
    }
    local ctrl = dialectAutoMod.createDialectAutoController(depsCtrl)
    local cs = cmdA.createCommandState(state, ctrl)
    local deps = {
      state = cs,
      outputPrint = function(line) printed[#printed + 1] = line end,
      onDialectAuto = function() return ctrl.requestAuto() end,
    }
    cmdA.runPluginCommand('dialekt auto', deps)
    h.deepEq(printed, { m.translate('dialect.set', { dialect = 'krasnolud' }, 'pl') })
    ctrl.destroy()

    depsCtrl.getMirrorRace = function() return nil end
    local ctrl2 = dialectAutoMod.createDialectAutoController(depsCtrl)
    deps.onDialectAuto = function() return ctrl2.requestAuto() end
    printed = {}
    deps.outputPrint = function(line) printed[#printed + 1] = line end
    depsCtrl.outputPrint = function(line) printed[#printed + 1] = line end
    cmdA.runPluginCommand('dialekt auto', deps)
    h.eq(#printed, 0, 'no immediate message when mirror race unknown')
    clock.advance(3000)
    h.deepEq(printed, { m.translate('dialect.fallback', { dialect = 'czlowiek' }, 'pl') })
    ctrl2.destroy()
    state.dispose()
  end },
  { name = "command handlers print saveFailed and never success text when store:set fails", fn = function()
    local s = makeEnv()
    local hFn = cmdA.createArkSylabCommandHandler(s.deps)
    local savePl = m.translate('error.saveFailed', {}, 'pl')
    local saveEn = m.translate('error.saveFailed', {}, 'en')
    local function lastIsSaveFailed()
      local last = s.printed[#s.printed]
      return last == savePl or last == saveEn
    end
    s.store.set = function() return false end

    hFn('/arksylab kolory otwarte #123456')
    assert(lastIsSaveFailed(), 'color save failure must print saveFailed, got: ' .. tostring(s.printed[#s.printed]))
    h.eq(s.colorsChangedCount(), 0)

    hFn('/arksylab kolory reset')
    assert(lastIsSaveFailed(), 'reset save failure must print saveFailed')
    h.eq(s.colorsChangedCount(), 0)

    hFn('/arksylab dialekt elf')
    assert(lastIsSaveFailed(), 'dialect save failure must print saveFailed')
    h.eq(s.rawState.getDialectMode(), 'auto')

    local echoArg = s.rawState.getEcho() and 'off' or 'on'
    hFn('/arksylab echo ' .. echoArg)
    assert(lastIsSaveFailed(), 'echo save failure must print saveFailed')
    h.eq(s.rawState.getEcho() and 'on' or 'off', echoArg == 'off' and 'on' or 'off')
    s.rawState.dispose()
  end },
}
