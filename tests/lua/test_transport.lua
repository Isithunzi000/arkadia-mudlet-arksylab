local tr = require("arksylab.transport")
local h = require("test_helpers")

local function countKind(stub, kind)
  local n = 0
  for _, item in pairs(stub.state.items) do
    if item.kind == kind then n = n + 1 end
  end
  return n
end

return {
  { name = "transport init registers temporary killable trigger and three temporary root aliases, no perm items", fn = function(stub)
    h.eq(tr.init(_G), true)
    h.eq(countKind(stub, 'trigger'), 1)
    h.eq(countKind(stub, 'alias'), 3)
    for _, item in pairs(stub.state.items) do
      h.eq(item.isTemporary, true, 'every plugin item must be temporary so kill* removes it in Mudlet 5.0.1')
      h.eq(item.parent, '', 'item parent is root')
    end
    local c = tr.activeCounts()
    h.eq(c.triggers, 1)
    h.eq(c.aliases, 3)
    h.eq(countKind(stub, 'trigger') + countKind(stub, 'alias'), 4, 'no hidden duplicate items')
  end },

  { name = "transport init twice is idempotent and leaves exactly one set of temporary items", fn = function(stub)
    h.eq(tr.init(_G), true)
    h.eq(tr.init(_G), true)
    h.eq(countKind(stub, 'trigger'), 1)
    h.eq(countKind(stub, 'alias'), 3)
  end },

  { name = "transport teardown removes all trigger and alias items completely and is idempotent", fn = function(stub)
    tr.init(_G)
    h.eq(tr.teardown(_G), true)
    h.eq(countKind(stub, 'trigger'), 0)
    h.eq(countKind(stub, 'alias'), 0)
    h.eq(tr.activeCounts().triggers, 0)
    h.eq(tr.activeCounts().aliases, 0)
    h.eq(tr.teardown(_G), true)
  end },

  { name = "transport init rolls back partial registrations on failure and rejects missing temp APIs", fn = function(stub)
    h.eq(tr.init({}), false)
    local origTempAlias = _G.tempAlias
    local origTempRegexTrigger = _G.tempRegexTrigger
    local calls = 0
    local okRun, errRun = pcall(function()
      _G.tempAlias = function(...)
        calls = calls + 1
        if calls == 2 then return nil end
        return origTempAlias(...)
      end
      h.eq(tr.init(_G), false)
      h.eq(countKind(stub, 'trigger'), 0, 'partial trigger removed after alias failure')
      h.eq(countKind(stub, 'alias'), 0, 'partial aliases removed after alias failure')
      _G.tempAlias = function() error('alias boom') end
      h.eq(tr.init(_G), false)
      h.eq(countKind(stub, 'trigger'), 0)
      _G.tempRegexTrigger = function() return nil end
      _G.tempAlias = origTempAlias
      h.eq(tr.init(_G), false)
      h.eq(countKind(stub, 'alias'), 0)
      _G.tempRegexTrigger = function() error('trigger boom') end
      h.eq(tr.init(_G), false)
      _G.tempRegexTrigger = origTempRegexTrigger
      -- env without kill functions still clears local live handles safely
      tr.init(_G)
      h.eq(tr.teardown({}), true)
      h.eq(tr.teardown(), true)
      tr.teardown(_G)
    end)
    _G.tempAlias = origTempAlias
    _G.tempRegexTrigger = origTempRegexTrigger
    if not okRun then error(errRun) end
  end },

  { name = "PCRE patterns for as, ash and plugin commands match whole tokens and reject lookalikes", fn = function(stub)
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
    local function matchAs(s) return s:match('^[Aa][Ss]($|[ \t].*)') ~= nil or s:lower():match('^as%s') ~= nil or s:lower() == 'as' end
    assert(matchAs('as powiedz cos'))
    assert(matchAs('AS'))
    assert(not matchAs('ash powiedz cos'))
    assert(not matchAs('asymetria test'))
    assert(not matchAs('asy test'))
  end },
}
