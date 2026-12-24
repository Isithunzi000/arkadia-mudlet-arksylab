-- Pure send-side adapter logic (port of www send.js to Lua 5.1, Mudlet token rules).
-- Explicit object token: only ob_<number> (/^ob_%d+$/). '@' is never expanded and
-- object 'shortcut' is never read. Local 'as'/'ash' prefix is stripped from game command.
-- All in-game messages are pure ASCII (Arkadia does not support diacritics).

local coreSend = require('arksylab.sendcheck')
local coreCmd = require('arksylab.commands')
local messagesMod = require('arksylab.messages')
local indexMod = require('arksylab.index')
local syllMod = require('arksylab.syllables')
local targetMod = require('arksylab.targetparse')
local speechMod = require('arksylab.speechparse')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

M.NO_CONTENT_MSG = 'Brak tresci wiadomosci - nic nie wyslano.'
M.TARGET_REFUSAL_MSG = 'Nie rozpoznano odbiorcy lub brak tresci wiadomosci - nic nie wyslano.'
M.SEND_FAIL_MSG = 'Nie udalo sie wyslac zakodowanej wypowiedzi.'
M.SEND_ERROR_MSG = 'Blad wysylki ArkSylab - nic nie wyslano.'
M.NO_CSPRNG_MSG = 'Brak bezpiecznego zrodla losowosci - nic nie wyslano.'


local defaultCodecInst = nil
local function getDefaultCodec()
  if defaultCodecInst == nil then
    defaultCodecInst = indexMod.createCodec({ tables = syllMod.loadDefaultDialects(), profile = arkProfile })
  end
  return defaultCodecInst
end

local function trim(s)
  return (tostring(s or ''):match('^%s*(.-)%s*$'))
end

local function translateOr(key, params, locale, fallback)
  local t = messagesMod.translate(key, params or {}, locale)
  if t ~= nil then return t end
  return fallback
end

function M.buildPhrasePool(deps, preferCase)
  return targetMod.buildPhrasePool(deps, preferCase)
end

function M.wordsMatch(typed, base)
  return targetMod.wordsMatch(typed, base)
end

function M.pickTarget(text, preferCase, allowSingleWordFallback, deps)
  return targetMod.pickTarget(text, preferCase, allowSingleWordFallback, deps, nil)
end

local function refuse(msg)
  return { kind = 'refuse', message = msg }
end

function M.decideSend(argsText, mode, deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local codec = deps.codec or getDefaultCodec()
  local locale = profile.locale or 'pl'
  local frame = speechMod.parseSpeechFrame(profile, argsText)
  if frame.mode == 'refuse' then return refuse(M.NO_CONTENT_MSG) end
  if frame.mode == 'unknown_carrier' then
    return refuse(translateOr('error.unknownCarrier',
      { token = frame.token, valid = table.concat(profile.carrierCommands, ' ') },
      locale, 'Nieznana komenda mowy.'))
  end
  local carrier = frame.carrier
  local adverb = (frame.adverb ~= '') and frame.adverb or nil
  local recipient, text = nil, frame.text
  if frame.mode == 'target' then
    local picked = targetMod.pickTarget(frame.text, frame.preferCase, true, deps, nil)
    if picked.error then return refuse(M.TARGET_REFUSAL_MSG) end
    recipient = frame.recipientPrefix .. picked.target
    text = picked.content
  end

  if recipient ~= nil and (recipient:find(';', 1, true) or recipient:find('#', 1, true)) then
    return refuse(M.TARGET_REFUSAL_MSG)
  end
  if adverb ~= nil and (adverb:find(';', 1, true) or adverb:find('#', 1, true)) then
    return refuse(M.NO_CONTENT_MSG)
  end
  if text:match('^%s*$') then return refuse(M.NO_CONTENT_MSG) end

  local hasPass = true
  if type(deps.hasPassphrase) == 'function' then hasPass = deps.hasPassphrase() end
  local keyDeriving = false
  if type(deps.isDerivingKey) == 'function' then keyDeriving = deps.isDerivingKey() == true end
  local check = coreSend.checkSend({
    profile = profile, carrier = carrier, text = text, mode = mode, hasPassphrase = hasPass, keyDeriving = keyDeriving,
  })
  if not check.ok then
    if check.code == coreSend.SEND_ERRORS.UNKNOWN_CARRIER then
      return refuse(translateOr('error.unknownCarrier',
        { token = carrier, valid = table.concat(profile.carrierCommands, ' ') }, locale, 'Nieznana komenda mowy.'))
    end
    if check.code == coreSend.SEND_ERRORS.KEYED_NEEDS_PASSPHRASE then
      return refuse(translateOr('error.keyedNeedsPassphrase', {}, locale, 'Tryb haslowy wymaga hasla.'))
    end
    if check.code == coreSend.SEND_ERRORS.KEY_DERIVING then
      return refuse(translateOr('error.keyedDeriving', {}, locale, 'Klucz jest jeszcze obliczany.'))
    end
    if check.code == coreSend.SEND_ERRORS.OVER_LIMIT then
      return refuse(translateOr('error.overLimit', {
        mode = (mode == 'open') and 'jawny' or 'haslowy',
        max = check.max or 0,
        actual = check.actual or 0,
      }, locale, 'Za dluga tresc.'))
    end
    return refuse(M.NO_CONTENT_MSG)
  end

  local wire, errKind = nil, nil
  local okEncode = pcall(function()
    local key = (mode == 'keyed' and type(deps.getKey) == 'function') and deps.getKey() or nil
    if mode == 'keyed' and not key then errKind = 'nokey' error('no key') end
    if mode == 'keyed' and type(deps.hasCsprng) == 'function' and deps.hasCsprng() ~= true then
      errKind = 'nocsprng' error('no csprng')
    end
    local dialectId = 0
    if type(deps.getDialectId) == 'function' then dialectId = deps.getDialectId() end
    local encOpts = { mode = mode, dialectId = dialectId, key = key }
    if deps.rng ~= nil then encOpts.rng = deps.rng end
    local enc = codec.encodeForSend(text, encOpts)
    if #enc.wire > profile.maxWireChars then errKind = 'badwire' error('wire too long') end
    wire = enc.wire
  end)
  if not okEncode or not wire then
    if errKind == 'nokey' then
      return refuse(translateOr('error.keyedNeedsPassphrase', {}, locale, 'Tryb haslowy wymaga hasla.'))
    end
    if errKind == 'nocsprng' then
      return refuse(M.NO_CSPRNG_MSG)
    end
    return refuse(M.NO_CONTENT_MSG)
  end

  local okBuild, result = pcall(function()
    local full = coreSend.buildSendLine({ profile = profile, mode = mode, carrier = carrier, adverb = adverb, recipient = recipient, wire = wire })
    local prefix = profile.sendPrefixes[mode]
    if type(prefix) ~= 'string' or full:sub(1, #prefix + 1) ~= prefix .. ' ' then return nil end
    local command = full:sub(#prefix + 2)
    if command:sub(1, #carrier) ~= carrier then return nil end
    return { kind = 'game', command = command, carrier = carrier, text = text, adverb = adverb, recipient = recipient, wire = wire }
  end)
  if not okBuild or not result then return refuse(M.NO_CONTENT_MSG) end
  return result
end

function M.createAsAshHandler(deps)
  local function safePrint(text)
    pcall(function() deps.outputPrint(text) end)
  end
  return function(command)
    if type(command) ~= 'string' then return false end
    local s = command:match('^%s*(.-)%s*$')
    local low = s:lower()
    local mode, rest = nil, nil
    if low:sub(1, 3) == 'ash' and (low:sub(4, 4) == '' or low:sub(4, 4):match('%s')) then
      mode = 'keyed'
      rest = s:sub(4)
    elseif low:sub(1, 2) == 'as' and (low:sub(3, 3) == '' or low:sub(3, 3):match('%s')) then
      mode = 'open'
      rest = s:sub(3)
    else
      return false
    end
    local argsText = trim(rest)
    local ok, res = pcall(function()
      local okDec, decision = pcall(M.decideSend, argsText, mode, deps)
      if not okDec or type(decision) ~= 'table' then
        safePrint(M.SEND_ERROR_MSG)
        return true
      end
      if decision.kind == 'refuse' then
        safePrint(decision.message)
        return true
      end
      local okSend, r = pcall(function() return deps.sendQuiet(decision.command) end)
      if not okSend or r == false then
        safePrint(M.SEND_FAIL_MSG)
      end
      return true
    end)
    if not ok then
      safePrint(M.SEND_ERROR_MSG)
      return true
    end
    return res
  end
end

return M
