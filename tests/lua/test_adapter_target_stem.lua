local s = require("arksylab.adapter.send")
local h = require("test_helpers")

local function depsFor(objects, forms)
  return {
    getObjects = function() return objects end,
    getOdmianaForms = forms or function() return nil end,
  }
end

return {
  { name = "stem: order independence when shared first word differs in second word", fn = function()
    local base = { { num = 1, desc = 'stary karczmarz' }, { num = 2, desc = 'stary zbrojmistrz' }, { num = 3, desc = 'mieszkaniec' } }
    local perms = { {1,2,3}, {1,3,2}, {2,1,3}, {2,3,1}, {3,1,2}, {3,2,1} }
    for _, p in ipairs(perms) do
      local objs = { base[p[1]], base[p[2]], base[p[3]] }
      local d = s.decideSend('szepnij staremu karczmarzowi halo', 'open', depsFor(objs))
      h.eq(d.kind, 'game')
      h.eq(d.recipient, 'staremu karczmarzowi')
      h.eq(d.text, 'halo')
    end
  end },

  { name = "stem: identical desc split identical, ob_ explicit, @ NOT expanded to ob_ in Mudlet/www rule", fn = function()
    local objs = { { num = 11, desc = 'szary karczmarz' }, { num = 12, desc = 'szary karczmarz' } }
    local r2 = s.decideSend('szepnij szaremu karczmarzowi halo', 'open', depsFor(objs))
    h.eq(r2.recipient, 'szaremu karczmarzowi')
    local explicitOb = s.decideSend('szepnij ob_12 szaremu karczmarzowi halo', 'open', depsFor(objs))
    h.eq(explicitOb.recipient, 'ob_12')
    h.eq(explicitOb.text, 'szaremu karczmarzowi halo')
    local at = s.decideSend('szepnij @2 szaremu karczmarzowi halo', 'open', depsFor(objs))
    h.eq(at.recipient, '@2')
    h.eq(at.text, 'szaremu karczmarzowi halo')
  end },

  { name = "stem: longer N wins only with content left over; function words match literally", fn = function()
    local objs = { { num = 1, desc = 'cichy elf' }, { num = 2, desc = 'cichy elf z lasu' } }
    local longOne = s.decideSend('szepnij cichemu elfowi z lasu halo', 'open', depsFor(objs))
    h.eq(longOne.recipient, 'cichemu elfowi z lasu')
    local shortMsg = s.decideSend('szepnij cichemu elfowi halo', 'open', depsFor(objs))
    h.eq(shortMsg.recipient, 'cichemu elfowi')
    local shortForm = s.decideSend('szepnij krotki napis na scianie tresc', 'open', depsFor({ { num = 3, desc = 'krotki napis na scianie' } }))
    h.eq(shortForm.recipient, 'krotki napis na scianie')
    h.eq(shortForm.text, 'tresc')
  end },

  { name = "stem: no match uses single-word fallback and non-targeted carriers skip stem match", fn = function()
    local objs = { { num = 5, desc = 'gruby mezczyzna w fartuchu' } }
    local d = s.decideSend('szepnij karczmarzowi halo swiat', 'open', depsFor(objs))
    h.eq(d.kind, 'game')
    h.eq(d.recipient, 'karczmarzowi')
    h.eq(d.text, 'halo swiat')
    local k = s.decideSend('krzyknij wielkouchemu cichemu elfowi halo', 'open', depsFor(objs))
    h.eq(k.kind, 'game')
    h.eq(k.recipient, nil)
    h.eq(k.text, 'wielkouchemu cichemu elfowi halo')
  end },

  { name = "pool from cache has priority over stem match", fn = function()
    local cachedForms = { cases = { Celownik = 'szaremu karczmarzowi' }, keywords = { 'barman' } }
    local d = s.decideSend('szepnij szaremu karczmarzowi halo', 'open', depsFor({ { num = 7, desc = 'szary karczmarz' } }, function() return cachedForms end))
    h.eq(d.kind, 'game')
    h.eq(d.recipient, 'szaremu karczmarzowi')
    h.eq(d.text, 'halo')
  end },
}
