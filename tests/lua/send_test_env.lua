-- Shared send test dependency factory (www core_send pattern, pure ASCII assertions).
local sMod = require("arksylab.sendcheck")
local fMod = require("arksylab.frame")
local idx = require("arksylab.index")
local syll = require("arksylab.syllables")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

local codec = idx.createCodec({ tables = syll.loadDefaultDialects(), profile = ark })

local ODM_FORMS = {
  Mianownik = 'szary dziarski czlowiek',
  Dopelniacz = 'szarego dziarskiego czlowieka',
  Celownik = 'szaremu dziarskiemu czlowiekowi',
  Biernik = 'szarego dziarskiego czlowieka',
  Narzednik = 'szarym dziarskim czlowiekiem',
  Miejscownik = 'szarym dziarskim czlowieku',
}

local function makeSendDeps(over)
  over = over or {}
  local sent, printed = {}, {}
  local objects = over.objects or {
    { num = 101, desc = 'szary dziarski czlowiek' },
    { num = 102, desc = 'mlody wysoki elf' },
  }
  local key = over.key or string.rep(string.char(5), 32)
  local getKeyCalls = 0
  local deps = {
    profile = ark,
    codec = codec,
    sendQuiet = function(command)
      if over.sendThrows then error('transport error') end
      if over.sendReturnsFalse then return false end
      sent[#sent + 1] = command
      return true
    end,
    outputPrint = function(text) printed[#printed + 1] = text end,
    getObjects = over.objectsThrow and function() error('objects unavailable') end or function() return objects end,
    hasPassphrase = over.hasPassphrase or function() return true end,
    getKey = over.getKey or function() getKeyCalls = getKeyCalls + 1 return key end,
    getDialectId = over.getDialectId or function() return 0 end,
    getOdmianaForms = over.getOdmianaForms or function(desc)
      if desc == 'szary dziarski czlowiek' then return { cases = ODM_FORMS, keywords = { 'karczmarz', 'wlasciciel' } } end
      return nil
    end,
    rng = over.rng or h.rngSeq(1234),
  }
  if over.hasCsprng ~= nil then deps.hasCsprng = over.hasCsprng end
  return deps, sent, printed, function() return getKeyCalls end
end

return { deps = makeSendDeps, codec = codec, ODM_FORMS = ODM_FORMS }
