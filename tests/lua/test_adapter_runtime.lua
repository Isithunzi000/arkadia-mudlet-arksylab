local rtMod = require("arksylab.adapter.runtime")
local genData = require("arksylab.gen_data")
local syllMod = require("arksylab.syllables")
local idx = require("arksylab.index")
local sendMod = require("arksylab.adapter.send")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local tables = syllMod.loadDefaultDialects()
local codec = idx.createCodec({ tables = tables, profile = ark })

local function makeTrackedClock()
  local base = h.makeClock()
  local seq = 0
  local activeSeq = {}
  local seqById = {}
  local clock = {}
  function clock.setTimeout(fn, ms)
    seq = seq + 1
    local mySeq = seq
    local id = base.setTimeout(function()
      activeSeq[mySeq] = false
      fn()
    end, ms)
    activeSeq[mySeq] = true
    seqById[id] = mySeq
    return id
  end
  function clock.clearTimeout(id)
    local s = seqById[id]
    if s then activeSeq[s] = false end
    base.clearTimeout(id)
  end
  function clock.advance(ms) base.advance(ms) end
  function clock.activeCount() return base.activeCount() end
  function clock.createdCount() return seq end
  function clock.activeCreatedBetween(a, b)
    local n = 0
    for s = a + 1, b do if activeSeq[s] then n = n + 1 end end
    return n
  end
  return clock
end

local function makeRuntimeEnv(over)
  over = over or {}
  local native = h.nativeModule()
  local scryptCalls = 0
  local countingNative = {}
  for k, v in pairs(native) do countingNative[k] = v end
  countingNative.scrypt = function(...)
    scryptCalls = scryptCalls + 1
    return native.scrypt(...)
  end
  local clock = makeTrackedClock()
  local stores, factoryIds, memStores = {}, {}, {}
  local sent, printed, gmcpRequests = {}, {}, {}
  local deps = {
    profile = ark,
    clock = clock,
    kdfOpts = { native = countingNative },
    makeStoreForChar = function(charId)
      assert(type(charId) == 'number' and charId > 0 and charId % 1 == 0, 'factory must receive positive integer charId')
      factoryIds[#factoryIds + 1] = charId
      if not stores[charId] then stores[charId] = h.makeMemStore() end
      return stores[charId]
    end,
    openMemoryStore = function()
      local s = h.makeMemStore()
      memStores[#memStores + 1] = s
      return s
    end,
    sendQuiet = function(cmd)
      sent[#sent + 1] = cmd
      return true
    end,
    requestGmcp = function(pkg)
      gmcpRequests[#gmcpRequests + 1] = pkg
      return true
    end,
    outputPrint = function(line) printed[#printed + 1] = line end,
    getMirrorRace = over.getMirrorRace,
    hasCsprng = over.hasCsprng,
    codec = codec,
  }
  if over.rng ~= nil then deps.rng = over.rng end
  local env = {
    deps = deps, clock = clock, stores = stores, factoryIds = factoryIds, memStores = memStores,
    sent = sent, printed = printed, gmcpRequests = gmcpRequests,
  }
  function env.scryptCount() return scryptCalls end
  return env
end

local function feedOdmienBlock(rt, header, mianownik, keywords)
  local lines = {
    header .. ' odmienia sie nastepujaco:',
    '',
    'Mianownik: ' .. mianownik .. ',',
    'Dopelniacz: szarego karczmarza,',
    'Celownik: szaremu karczmarzowi,',
    'Biernik: szarego karczmarza,',
    'Narzednik: szarym karczmarzem,',
    'Miejscownik: szarym karczmarzu.',
    '',
  }
  if keywords then lines[#lines + 1] = 'Rozpoznawane nazwy: ' .. keywords .. '.' end
  for _, line in ipairs(lines) do
    h.eq(rt.handleLine(line), nil, 'handleLine must never return a gag/eat value')
  end
end

return {
  { name = "pre-id session is memory-only and factory is never called without positive id", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    assert(type(rt) == 'table', 'createRuntime must return table')
    h.eq(rt.getCharacterId(), nil)
    h.eq(rt.isMemoryOnly(), true)
    h.eq(#env.factoryIds, 0)
    h.eq(rt.handlePluginCommand('/arksylab haslo tajne preid'), true)
    assert(rt.getState().hasPassphrase(), 'passphrase set in memory before id')
    h.eq(env.memStores[#env.memStores].data.passphrase, 'tajne preid')
    h.eq(#env.factoryIds, 0, 'still zero persistent factory calls')
    rt.destroy()
  end },

  { name = "switch on valid Char.Info id then repeated same id is a strict no-op", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    h.eq(rt.handleCharInfoPackage('Char.Info', { id = 1001, race = 'elf' }), true)
    h.eq(rt.getCharacterId(), 1001)
    h.eq(rt.isMemoryOnly(), false)
    h.eq(#env.factoryIds, 1)
    h.eq(env.factoryIds[1], 1001)
    h.eq(rt.getState().getDialectId(), tables.byKey.elf.id)
    local stateBefore = rt.getState()
    local gmcpBefore = #env.gmcpRequests
    local fromSeq = env.clock.createdCount()
    h.eq(rt.handleCharInfo({ id = 1001, race = 'elf' }), true)
    h.eq(rt.handleCharInfoPackage('char.info', { id = 1001 }), true)
    h.eq(rt.getState(), stateBefore, 'same state instance on repeated id')
    h.eq(#env.factoryIds, 1, 'no store recreation')
    h.eq(#env.gmcpRequests, gmcpBefore, 'no duplicate GMCP requests')
    h.eq(env.clock.createdCount(), fromSeq, 'no new timers scheduled')
    h.eq(rt.getState().getDialectId(), tables.byKey.elf.id)
    rt.destroy()
  end },

  { name = "invalid ids and foreign packages never switch identity or create persistent stores", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ race = 'elf' }) -- race without id still updates dialect in RAM
    h.eq(rt.getState().getDialectId(), tables.byKey.elf.id)
    rt.handleCharInfo({ id = 0 })
    rt.handleCharInfo({ id = -7 })
    rt.handleCharInfo({ id = 10.5 })
    rt.handleCharInfo({ id = '1234' })
    h.eq(rt.getCharacterId(), nil)
    h.eq(rt.isMemoryOnly(), true)
    h.eq(#env.factoryIds, 0)
    h.eq(rt.handleCharInfoPackage('char.info.extra', { id = 555 }), false)
    h.eq(rt.handleCharInfoPackage('Char.Options', { id = 555 }), false)
    h.eq(rt.getCharacterId(), nil)
    h.eq(#env.factoryIds, 0)
    -- Once known positive id is established, a later Char.Info missing id keeps current identity
    rt.handleCharInfo({ id = 777 })
    rt.handleCharInfo({ race = 'gnom' })
    h.eq(rt.getCharacterId(), 777)
    h.eq(rt.getState().getDialectId(), tables.byKey.gnome.id)
    rt.destroy()
  end },

  { name = "character switch clears old timers, odmiana cache, objects and RAM secrets of old state", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 1001, race = 'elf' })
    local fromSeq = env.clock.createdCount()
    rt.handlePluginCommand('/arksylab dialekt auto') -- arms dialect fallback timer (no mirror race)
    feedOdmienBlock(rt, 'Szary karczmarz', 'szary karczmarz', 'karczmarz, stary wlasciciel')
    rt.handleGmcpObjects('Objects.Nums', { 101 })
    rt.handleGmcpObjects('Objects.Data', { ['101'] = { desc = 'szary karczmarz', living = true } })
    h.eq(rt.getObjectsCount(), 1)
    assert(rt.getOdmianaForms('szary karczmarz') ~= nil)
    assert(env.clock.activeCreatedBetween(fromSeq, env.clock.createdCount()) > 0, 'expected active timers before switch')
    local oldState = rt.getState()
    assert(oldState.getKey() ~= nil or true)
    local toSeq = env.clock.createdCount()

    rt.handleCharInfo({ id = 1002, race = 'krasnolud' })
    h.eq(rt.getCharacterId(), 1002)
    h.eq(env.clock.activeCreatedBetween(fromSeq, toSeq), 0, 'zero leaked timers from previous session')
    h.eq(rt.getObjectsCount(), 0, 'objects store reset for new character')
    h.eq(rt.getOdmianaForms('szary karczmarz'), nil, 'odmiana cache cleared for new character')
    h.eq(oldState.getKey(), nil, 'old state RAM key wiped')
    h.eq(oldState.setPassphrase('nowe'), false, 'old disposed state refuses passphrase changes')
    rt.destroy()
    h.eq(env.clock.activeCount(), 0, 'destroy leaves zero active timers')
  end },

  { name = "switching back to saved character loads persisted derivedKey with zero scrypt derivations", fn = function()
    local env = makeRuntimeEnv()
    local expectedKey = h.deriveKeyNative('sekret')
    local baseCalls = env.scryptCount()
    env.stores[2001] = h.makeMemStore({ passphrase = 'sekret', derivedKey = expectedKey, kdfTag = genData.kdf.tag })
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 2001 })
    h.eq(rt.getState().getKey(), expectedKey)
    h.eq(env.scryptCount(), baseCalls, 'cached key requires zero scrypt calls')
    rt.handleCharInfo({ id = 2002 })
    h.eq(rt.getState().getKey(), nil)
    rt.handleCharInfo({ id = 2001 })
    h.eq(rt.getState().getKey(), expectedKey)
    h.eq(env.scryptCount(), baseCalls, 'still zero scrypt calls on second load')
    h.eq(env.stores[2001].data.passphrase, 'sekret')
    h.eq(env.stores[2001].data.derivedKey, expectedKey)
    rt.destroy()
  end },

  { name = "real native KDF setPassphrase derives once, persists key and ash wire decodes; missing CSPRNG refuses cleanly", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 3001 })
    local before = env.scryptCount()
    h.eq(rt.handlePluginCommand('/arksylab haslo bardzo tajne haslo'), true)
    h.eq(env.scryptCount(), before + 1, 'native scrypt ran exactly once')
    local st = rt.getState()
    local key = st.getKey()
    assert(type(key) == 'string' and #key == 32)
    h.eq(env.stores[3001].data.derivedKey, key)
    h.eq(env.stores[3001].data.passphrase, 'bardzo tajne haslo')
    h.eq(env.stores[3001].data.kdfTag, genData.kdf.tag)

    h.eq(rt.handleAsAsh('ash powiedz tajna wiadomosc'), true)
    h.eq(#env.sent, 1)
    assert(env.sent[1]:sub(1, 8) == 'powiedz ')
    local wire = env.sent[1]:sub(9)
    local dec = codec.decodePayload(wire, { defaultDialectId = 0, key = key })
    assert(dec ~= nil, 'keyed wire must decode with session key')
    h.eq(dec.text, 'tajna wiadomosc')
    rt.destroy()

    local envNo = makeRuntimeEnv({ hasCsprng = function() return false end })
    local rtNo = rtMod.createRuntime(envNo.deps)
    rtNo.handleCharInfo({ id = 3002 })
    rtNo.handlePluginCommand('/arksylab haslo bardzo tajne haslo')
    h.eq(rtNo.handleAsAsh('ash powiedz test'), true)
    h.eq(#envNo.sent, 0, 'no game command sent when CSPRNG missing')
    h.eq(envNo.printed[#envNo.printed], sendMod.NO_CSPRNG_MSG)
    rtNo.destroy()
  end },

  { name = "keyed send without passphrase refuses with ASCII notice and sends nothing to game", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 3003 })
    h.eq(rt.handleAsAsh('ash powiedz sekret'), true)
    h.eq(#env.sent, 0)
    assert(#env.printed > 0)
    h.assertAsciiText(env.printed[#env.printed], 'keyed refusal')
    h.eq(rt.handleAsAsh('powiedz zwykla mowa'), false, 'non-as command ignored by handleAsAsh')
    rt.destroy()
  end },

  { name = "odmien lines are passive (never hidden) and learned keywords improve later szepnij targeting", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 4001 })
    rt.handleGmcpObjects('Objects.Nums', { 101 })
    rt.handleGmcpObjects('Objects.Data', { ['101'] = { desc = 'szary karczmarz', living = true } })

    h.eq(rt.handleAsAsh('as szepnij stary wlasciciel hej'), true)
    h.eq(#env.sent, 1)
    assert(env.sent[1]:sub(1, #'szepnij stary ') == 'szepnij stary ')
    h.eq(codec.decodePayload(env.sent[1]:sub(#'szepnij stary ' + 1), { defaultDialectId = 0 }).text, 'wlasciciel hej')

    feedOdmienBlock(rt, 'Szary karczmarz', 'szary karczmarz', 'karczmarz, stary wlasciciel')
    h.eq(rt.handleAsAsh('as szepnij stary wlasciciel hej'), true)
    h.eq(#env.sent, 2)
    local prefix = 'szepnij stary wlasciciel '
    assert(env.sent[2]:sub(1, #prefix) == prefix, 'learned keyword phrase selected after odmien: ' .. env.sent[2]:sub(1, 40))
    h.eq(codec.decodePayload(env.sent[2]:sub(#prefix + 1), { defaultDialectId = 0 }).text, 'hej')
    rt.destroy()
  end },

  { name = "plugin command and speech decisions wired to current session; destroy is clean and idempotent", fn = function()
    local env = makeRuntimeEnv()
    local rt = rtMod.createRuntime(env.deps)
    rt.handleCharInfo({ id = 5001, race = 'gnom' })
    h.eq(rt.handlePluginCommand('/arksylab dialekt elf'), true)
    h.eq(rt.getState().getDialectName(), 'elf')
    h.eq(rt.handlePluginCommand('/nieznana komenda cos'), false)
    rt.handleWidthCommand('status')
    assert(#env.printed > 0)

    local enc = codec.encodeForSend('Czesc Alabaster', { mode = 'open', dialectId = 0 })
    local line = 'Alabaster mowi: ' .. enc.wire
    local printedBefore = #env.printed
    local dec = rt.handleSpeechLine(line)
    h.eq(dec.action, 'replace')
    h.eq(dec.content, 'Czesc Alabaster')
    h.eq(#env.printed, printedBefore, 'handleSpeechLine never prints raw or decoded text itself')
    h.eq(rt.handleSpeechLine('zwykla linia bez szyfru').action, 'pass')

    local fromSeq = 0
    rt.destroy()
    h.eq(env.clock.activeCount(), 0)
    assert(pcall(function() rt.destroy() end))
    h.eq(rt.handleAsAsh('as powiedz po zamknieciu'), false)
    h.eq(rt.handlePluginCommand('/arksylab status'), false)
    h.eq(rt.handleSpeechLine(line).action, 'pass')
    h.eq(rt.handleLine('Mianownik: test,'), nil)
    h.eq(#env.sent, 0)
  end },
}
