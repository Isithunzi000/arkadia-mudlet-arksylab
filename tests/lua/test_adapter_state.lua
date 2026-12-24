local stMod = require("arksylab.adapter.state")
local keyringMod = require("arksylab.keyring")
local h = require("test_helpers")

local RACE_EXPECT = {
  { 'czlowiek', 0, 'human' }, { 'elf', 1, 'elf' }, { 'gnom', 2, 'gnome' }, { 'krasnolud', 3, 'dwarf' },
  { 'polelf', 4, 'halfelf' }, { 'ogr', 5, 'ogre' }, { 'halfling', 6, 'halfling' }, { 'mutant', 7, 'mutant' },
}

local function makeFakeKdf()
  local calls = {}
  local pending = {}
  local kdf = {}
  function kdf:derive(pass, cb)
    calls[#calls + 1] = pass
    pending[#pending + 1] = cb
    return true, 'fallback_b'
  end
  function kdf.completeNext(okKey)
    local cb = table.remove(pending, 1)
    if cb then cb(okKey or string.rep(string.char(65), 32), nil) end
  end
  function kdf:cancel() end
  function kdf:hasCsprng() return true end
  return kdf, calls
end

return {
  { name = "keyring-backed state: key derived once asynchronously, RAM only in getKey, invalidated on change and reset", fn = function()
    local store = h.makeMemStore({ passphrase = 'TajneHaslo321', derivedKey = string.rep(string.char(5), 32), kdfTag = require('arksylab.gen_data').kdf.tag })
    local kdf, calls = makeFakeKdf()
    local kr = keyringMod.new({ store = store, kdf = kdf })
    local st = stMod.createCharacterState({ store = store, keyring = kr })
    h.eq(st.hasPassphrase(), true)
    h.eq(#calls, 0, 'load must not derive when cached key and tag valid')
    h.eq(st.load(), true)
    local k1 = st.getKey()
    assert(type(k1) == 'string' and #k1 == 32)
    h.eq(st.getKey(), k1)
    h.eq(#calls, 0)
    h.eq(st.passStateLabel(), 'ustawione')

    local kdf2, calls2 = makeFakeKdf()
    local storeB = h.makeMemStore()
    local kr2 = keyringMod.new({ store = storeB, kdf = kdf2 })
    local st2 = stMod.createCharacterState({ store = storeB, keyring = kr2 })
    h.eq(st2.setPassphrase('InneHaslo987'), true)
    h.eq(st2.hasPassphrase(), true)
    h.eq(st2.getKey(), nil, 'RAM key must be nil until new derivation completes')
    h.eq(#calls2, 1)
    kdf2.completeNext(string.rep(string.char(7), 32))
    local k3 = st2.getKey()
    h.eq(k3, string.rep(string.char(7), 32))
    st2.dispose()
    h.eq(st2.getKey(), nil)
    st.dispose()
  end },

  { name = "derived key persisted next to passphrase reloads in a new session with zero new derivations", fn = function()
    local store = h.makeMemStore()
    local kdf1, calls1 = makeFakeKdf()
    local kr1 = keyringMod.new({ store = store, kdf = kdf1 })
    local st1 = stMod.createCharacterState({ store = store, keyring = kr1 })
    st1.setPassphrase('WspolneHaslo')
    h.eq(#calls1, 1)
    local keyBytes = string.rep(string.char(99), 32)
    kdf1.completeNext(keyBytes)
    h.eq(st1.getKey(), keyBytes)
    h.eq(store:get('derivedKey'), keyBytes)
    h.eq(store:get('kdfTag'), require('arksylab.gen_data').kdf.tag)
    st1.dispose()
    -- Relogin: fresh store instance reading same persisted fields
    local store2 = h.makeMemStore({ passphrase = store:get('passphrase'), derivedKey = store:get('derivedKey'), kdfTag = store:get('kdfTag') })
    local kdf2, calls2 = makeFakeKdf()
    local kr2 = keyringMod.new({ store = store2, kdf = kdf2 })
    local st2 = stMod.createCharacterState({ store = store2, keyring = kr2 })
    st2.load()
    h.eq(st2.getKey(), keyBytes)
    h.eq(#calls2, 0, 'relogin with saved key must perform zero scrypt runs')
    st2.dispose()
  end },

  { name = "colors: defaults, hex validation and lowercase, reset, damaged storage and copy getter", fn = function()
    local store = h.makeMemStore({ colors = { open = 'not-a-color', keyed = '#ABCDEF' } })
    local st = stMod.createCharacterState({ store = store })
    h.eq(stMod.isValidHexColor('#35c4ff'), true)
    h.eq(stMod.STORAGE_KEYS.colors, 'colors')
    h.eq(stMod.STORAGE_KEYS.width, 'width')
    h.eq(st.getColors().open, '#35c4ff')
    h.eq(st.getColors().keyed, '#abcdef')
    local c = st.getColors(); c.open = '#000000'
    h.eq(st.getColors().open, '#35c4ff')
    h.eq(st.setColor('open', '#12B34C'), true)
    h.eq(st.getColors().open, '#12b34c')
    h.eq(st.setColor('keyed', '#12345'), false)
    h.eq(st.setColor('bad-scope', '#123456'), false)
    st.resetColors()
    h.deepEq(st.getColors(), { open = '#35c4ff', keyed = '#b48cff' })
    st.dispose()
  end },

  { name = "eight GMCP race codes map to exact dialect IDs, manual beats auto and invalid manual falls back to auto", fn = function()
    for _, row in ipairs(RACE_EXPECT) do
      local st = stMod.createCharacterState({ store = h.makeMemStore() })
      local r = st.setDialectManual(row[1])
      h.eq(r.ok, true)
      h.eq(st.getDialectId(), row[2], row[1])
      h.eq(st.getDialectKey(), row[3], row[1])
      h.eq(st.getDialectMode(), 'manual')
      h.eq(st.getRace(), row[1])
      st.dispose()
    end
    local store = h.makeMemStore()
    local st = stMod.createCharacterState({ store = store })
    h.eq(st.getDialectMode(), 'auto')
    h.eq(st.setDialectManual('pluto').ok, false)
    st.setDialectRace('gnom')
    h.eq(st.getDialectId(), 2)
    st.setDialectManual('elf')
    local after = st.setDialectRace('gnom')
    h.eq(st.getDialectId(), 1)
    h.eq(after.fallback, false)
    local autoBack = st.setDialectModeAuto()
    h.eq(st.getDialectId(), 2)
    h.eq(autoBack.fallback, false)
    local fb = st.setDialectRace('nieznana-rasa')
    h.eq(st.getDialectId(), 0)
    h.eq(fb.fallback, true)
    h.eq(st.getDialectName(), 'czlowiek')
    store:set('dialect', { mode = 'manual', race = 'pluto' })
    st.reload()
    h.eq(st.getDialectMode(), 'auto')
    store:set('passphrase', 12345)
    st.reload()
    h.eq(st.hasPassphrase(), false)
    st.dispose()
  end },

  { name = "character change subscription reloads state and dispose unsubscribes and clears RAM key", fn = function()
    local stores = {
      ['posta-a'] = h.makeMemStore({ passphrase = 'HasloA', colors = { open = '#101010', keyed = '#202020' }, dialect = { mode = 'manual', race = 'elf' } }),
      ['posta-b'] = h.makeMemStore({ passphrase = 'HasloB', colors = { open = '#303030', keyed = '#404040' }, dialect = { mode = 'auto' } }),
    }
    local activeStore = stores['posta-a']
    local listeners = {}
    local storeProxy = {
      get = function(self, k) return activeStore:get(k) end,
      set = function(self, k, v) return activeStore:set(k, v) end,
      remove = function(self, k) return activeStore:remove(k) end,
    }
    local st = stMod.createCharacterState({
      store = storeProxy,
      subscribeCharacterChange = function(fn)
        listeners[#listeners + 1] = fn
        return function()
          for i, f in ipairs(listeners) do if f == fn then table.remove(listeners, i) break end end
        end
      end,
    })
    h.eq(#listeners, 1)
    h.eq(st.getDialectId(), 1)
    activeStore = stores['posta-b']
    for _, fn in ipairs(h.shallowCopy(listeners)) do fn('posta-b') end
    h.eq(st.getColors().open, '#303030')
    h.eq(st.getDialectMode(), 'auto')
    h.eq(st.getRace(), nil)
    st.dispose()
    h.eq(#listeners, 0)
    h.eq(st.hasPassphrase(), false)
    st.dispose()
  end },

  { name = "empty setPassphrase refuses without wiping existing passphrase, setEcho persists", fn = function()
    local store = h.makeMemStore()
    local st = stMod.createCharacterState({ store = store })
    h.eq(st.setPassphrase('PierwszeHaslo'), true)
    h.eq(st.hasPassphrase(), true)
    h.eq(st.setPassphrase(''), false)
    h.eq(st.hasPassphrase(), true)
    h.eq(store:get('passphrase'), 'PierwszeHaslo')
    st.resetPassphrase()
    h.eq(st.hasPassphrase(), false)
    h.eq(st.getKey(), nil)
    h.eq(store:get('passphrase'), nil)
    h.eq(st.setEcho(true), true)
    h.eq(st.getEcho(), true)
    h.eq(store:get('echo'), true)
    st.setEcho(false)
    h.eq(st.getEcho(), false)
    st.dispose()
  end },
  { name = "failed store:set rolls back echo, color, resetColors and dialect setters without reporting success", fn = function()
    local inner = h.makeMemStore({
      colors = { open = '#111111', keyed = '#222222' },
      echo = false,
      dialect = { mode = 'manual', race = 'gnom' },
    })
    local failWrites = false
    local proxy = {
      get = function(self, k) return inner:get(k) end,
      set = function(self, k, v) if failWrites then return false end return inner:set(k, v) end,
      remove = function(self, k) return inner:remove(k) end,
      update = function(self, fn) return inner:update(fn) end,
    }
    local st = stMod.createCharacterState({ store = proxy })
    failWrites = true
    local okC, whyC = st.setColor('open', '#abcdef')
    h.eq(okC, false)
    h.eq(whyC, 'save')
    h.eq(st.getColors().open, '#111111')
    h.eq(st.resetColors(), false)
    h.eq(st.getColors().open, '#111111')
    local eVal, eSaved = st.setEcho(true)
    h.eq(eVal, false)
    h.eq(eSaved, false)
    h.eq(st.getEcho(), false)
    local dm = st.setDialectManual('elf')
    h.eq(dm.ok, false)
    h.eq(dm.reason, 'save')
    h.eq(st.getDialectMode(), 'manual')
    h.eq(st.getRace(), 'gnom')

    failWrites = false
    local okAuto = st.setDialectModeAuto()
    h.eq(okAuto.saveFailed, false)
    h.eq(st.getDialectMode(), 'auto')
    failWrites = false
    local backManual = st.setDialectManual('elf')
    h.eq(backManual.ok, true, "manual switch should succeed with working store")
    h.eq(st.getDialectMode(), 'manual')
    failWrites = true
    local failedAuto = st.setDialectModeAuto()
    h.eq(failedAuto.saveFailed, true)
    h.eq(st.getDialectMode(), 'manual')
    h.eq(st.getRace(), 'elf')
    st.dispose()
  end },
}
