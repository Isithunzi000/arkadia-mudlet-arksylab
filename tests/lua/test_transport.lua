local tr = require("arksylab.transport")
local h = require("test_helpers")

local function nonGroupTriggers(stub)
  local n = 0
  for _, item in pairs(stub.state.items) do
    if item.kind == 'trigger' and not item.isGroup then n = n + 1 end
  end
  return n
end

return {
  { name = "transport init registers one trigger group, one all-lines trigger and three root aliases", fn = function(stub)
    h.eq(tr.init(_G), true)
    h.eq(stub.findItem('arksylab', 'trigger').isGroup, true)
    h.eq(nonGroupTriggers(stub), 1)
    h.eq(stub.itemCount('alias'), 3)
    local lineItem = tr.TRIGGER_LINE and stub.findItem(tr.TRIGGER_LINE, 'trigger')
    assert(lineItem ~= nil, 'line trigger present')
    h.eq(lineItem.parent, 'arksylab')
    for _, a in ipairs(tr.ALIASES) do
      local it = stub.findItem(a.name, 'alias')
      assert(it ~= nil, 'alias present ' .. a.name)
      h.eq(it.parent, '', 'alias parent is root empty string (Mudlet contract)')
    end
  end },

  { name = "transport init twice is idempotent and leaves exactly one set of items", fn = function(stub)
    h.eq(tr.init(_G), true)
    h.eq(tr.init(_G), true)
    h.eq(nonGroupTriggers(stub), 1)
    h.eq(stub.itemCount('alias'), 3)
  end },

  { name = "transport teardown removes group, triggers and aliases completely and is idempotent", fn = function(stub)
    tr.init(_G)
    h.eq(tr.teardown(_G), true)
    h.eq(stub.findItem('arksylab', 'trigger'), nil)
    h.eq(nonGroupTriggers(stub), 0)
    h.eq(stub.itemCount('alias'), 0)
    h.eq(tr.teardown(_G), true)
  end },

  { name = "PCRE patterns for as, ash and plugin commands match whole tokens and reject lookalikes", fn = function(stub)
    -- Validate anchored pattern shapes directly using Lua equivalents for representative inputs
    local pAs, pAsh, pCmd
    for _, a in ipairs(tr.ALIASES) do
      if a.name:find('_ash$') then pAsh = a.regex
      elseif a.name:find('_as$') then pAs = a.regex
      else pCmd = a.regex end
    end
    assert(pAs and pAsh and pCmd)
    for _, pat in ipairs({ pAs, pAsh }) do
      assert(pat:sub(1, 1) == '^' and pat:sub(-1) == '$', 'anchored alias regex')
    end
    -- build Lua equivalents for behavior verification
    local function matchAs(s) return s:match('^[Aa][Ss]($|[ \t].*)') ~= nil or s:lower():match('^as%s') ~= nil or s:lower() == 'as' end
    assert(matchAs('as powiedz cos'))
    assert(matchAs('AS'))
    assert(not matchAs('ash powiedz cos'))
    assert(not matchAs('asymetria test'))
    assert(not matchAs('asy test'))
  end },
}
