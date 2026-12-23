local ob = require("arksylab.adapter.objects")
local h = require("test_helpers")

return {
  { name = "Objects.Nums is authoritative and prunes objects missing from a newer Nums list", fn = function()
    local s = ob.createObjectsStore()
    h.eq(s.handleGmcp('Objects.Nums', { 101, 102 }), true)
    s.handleGmcp('Objects.Data', { ['101'] = { desc = 'szary karczmarz', living = true, avatar = false }, ['102'] = { desc = 'mlody elf', living = true } })
    h.eq(#s.list(), 2)
    -- Object 101 leaves: new Nums has only 102
    s.handleGmcp('Objects.Nums', { 102 })
    local list = s.list()
    h.eq(#list, 1)
    h.eq(list[1].num, 102)
    h.eq(list[1].desc, 'mlody elf')
  end },

  { name = "Objects.Data partial updates merge into existing record without losing desc", fn = function()
    local s = ob.createObjectsStore()
    s.handleGmcp('Objects.Nums', { 101 })
    s.handleGmcp('Objects.Data', { ['101'] = { desc = 'stary karczmarz', hp = 6, living = true, avatar = false } })
    s.handleGmcp('Objects.Data', { ['101'] = { hp = 3 } })
    local list = s.list()
    h.eq(#list, 1)
    h.eq(list[1].desc, 'stary karczmarz')
    -- Data arriving before Nums (initial burst order) is retained and listed
    local s2 = ob.createObjectsStore()
    s2.handleGmcp('objects.data', { ['55'] = { desc = 'cichy elf' } })
    h.eq(#s2.list(), 1)
    h.eq(s2.list()[1].desc, 'cichy elf')
  end },

  { name = "package names matched case-insensitively and unrelated packages ignored", fn = function()
    local s = ob.createObjectsStore()
    h.eq(s.handleGmcp('char.info', { race = 'elf' }), false)
    h.eq(s.handleGmcp('Room.Info', { exits = { 'dol' } }), false)
    h.eq(s.handleGmcp('Objects.Info', { 1 }), false)
    h.eq(s.handleGmcp('objects.nums', { 7 }), true)
    h.eq(s.handleGmcp('OBJECTS.DATA', { ['7'] = { desc = 'zbrojny gnom' } }), true)
    h.eq(#s.list(), 1)
    h.eq(s.list()[1].desc, 'zbrojny gnom')
    -- Stale Data for an object absent from authoritative Nums is not resurrected
    s.handleGmcp('Objects.Data', { ['99'] = { desc = 'nieobecny ktos' } })
    h.eq(#s.list(), 1)
  end },

  { name = "filters avatar=true (own character) and living=false, tolerates malformed payloads", fn = function()
    local s = ob.createObjectsStore()
    s.handleGmcp('Objects.Nums', { 1, 2, 3, 4 })
    s.handleGmcp('Objects.Data', {
      ['1'] = { desc = 'wlasna postac', avatar = true, living = true },
      ['2'] = { desc = 'przedmiot na ziemi', living = false },
      ['3'] = { desc = 'NPC zywy', living = true, avatar = false },
      ['4'] = 'nie tabela',
    })
    s.handleGmcp('Objects.Nums', 'not a table')
    s.handleGmcp('Objects.Data', 123)
    local list = s.list()
    h.eq(#list, 1)
    h.eq(list[1].num, 3)
    h.eq(list[1].desc, 'NPC zywy')
  end },

  { name = "list returns fresh tables with only num and desc sorted by num, never shortcut", fn = function()
    local s = ob.createObjectsStore()
    s.handleGmcp('Objects.Nums', { 30, 10, 20 })
    s.handleGmcp('Objects.Data', {
      ['30'] = { desc = 'trzeci', shortcut = 'x' },
      ['10'] = { desc = 'pierwszy' },
      ['20'] = { desc = 'drugi' },
    })
    local a = s.list()
    h.eq(a[1].num, 10); h.eq(a[2].num, 20); h.eq(a[3].num, 30)
    for _, o in ipairs(a) do
      h.eq(h.countFields(o), 2)
      assert(o.shortcut == nil and o.avatar == nil)
    end
    a[1].desc = 'zmienione z zewnatrz'
    h.eq(s.list()[1].desc, 'pierwszy')
    s.clear()
    h.eq(#s.list(), 0)
    h.eq(s.count(), 0)
  end },

  { name = "source purity: objects store contains no timers, sends or game polling calls", fn = function()
    local raw = h.readFileBytes(h.testRoot() .. '/src/arksylab/adapter/objects.lua')
    for _, needle in ipairs({ 'tempTimer', 'sendGMCP', 'send(', 'Core.Supports', 'os.time', 'io.open' }) do
      assert(not raw:find(needle, 1, true), 'forbidden primitive in objects store: ' .. needle)
    end
  end },
}
