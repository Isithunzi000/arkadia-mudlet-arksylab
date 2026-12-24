-- Pure send-side adapter logic (port of www send.js to Lua 5.1, Mudlet token rules).
-- Explicit object token: only ob_<number> (/^ob_%d+$/). '@' is never expanded and
-- object 'shortcut' is never read. Local 'as'/'ash' prefix is stripped from game command.
-- All in-game messages are pure ASCII (Arkadia does not support diacritics).

local coreSend = require('arksylab.sendcheck')
local coreCmd = require('arksylab.commands')
local messagesMod = require('arksylab.messages')
local indexMod = require('arksylab.index')
local syllMod = require('arksylab.syllables')
local utf8 = require('arksylab.utf8')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

M.NO_CONTENT_MSG = 'Brak tresci wiadomosci - nic nie wyslano.'
M.TARGET_REFUSAL_MSG = 'Nie rozpoznano odbiorcy lub brak tresci wiadomosci - nic nie wyslano.'
M.SEND_FAIL_MSG = 'Nie udalo sie wyslac zakodowanej wypowiedzi.'
M.SEND_ERROR_MSG = 'Blad wysylki ArkSylab - nic nie wyslano.'
M.NO_CSPRNG_MSG = 'Brak bezpiecznego zrodla losowosci - nic nie wyslano.'

local CASE_NAMES = { 'Mianownik', 'Dopelniacz', 'Celownik', 'Biernik', 'Narzednik', 'Miejscownik' }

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

local function listObjects(deps)
  if type(deps.getObjects) ~= 'function' then return {} end
  local ok, list = pcall(deps.getObjects)
  if not ok or type(list) ~= 'table' then return {} end
  local out = {}
  for _, o in ipairs(list) do
    if type(o) == 'table' and o.avatar ~= true then out[#out + 1] = o end
  end
  return out
end

function M.buildPhrasePool(deps, preferCase)
  local byKey, out = {}, {}
  local function add(phrase, prefer)
    if type(phrase) ~= 'string' then return end
    local t = trim(phrase)
    if t == '' then return end
    local key = t:lower()
    local prev = byKey[key]
    if prev then
      prev.len = #t
      prev.prefer = (prefer or prev.prefer) and true or false
    else
      local entry = { key = key, len = #t, prefer = prefer and true or false }
      byKey[key] = entry
      out[#out + 1] = entry
    end
  end
  for _, o in ipairs(listObjects(deps)) do
    if type(o.desc) == 'string' and trim(o.desc) ~= '' then
      local base = trim(o.desc)
      local lowerBase = base:lower()
      add(base, false)
      local forms = deps.getOdmianaForms and deps.getOdmianaForms(lowerBase) or nil
      if type(forms) == 'table' then
        if type(forms.cases) == 'table' then
          for _, cn in ipairs(CASE_NAMES) do add(forms.cases[cn], cn == preferCase) end
        end
        if type(forms.keywords) == 'table' then
          for _, kw in ipairs(forms.keywords) do add(kw, false) end
        end
      end
    end
  end
  return out
end

local function findExplicitObjectToken(firstToken)
  if type(firstToken) == 'string' and firstToken:match('^ob_%d+$') then return firstToken end
  return nil
end

local function splitFirstToken(text)
  local t = trim(text)
  if t == '' then return { first = '', after = '' } end
  local first = t:match('^(%S+)') or t
  local after = trim(t:sub(#first + 1))
  return { first = first, after = after }
end

local function charLenAt(s, i)
  local b = string.byte(s, i)
  if b < 0x80 then return 1 elseif b < 0xE0 then return 2 elseif b < 0xF0 then return 3 else return 4 end
end

function M.wordsMatch(typed, base)
  local a = tostring(typed):lower()
  local b = tostring(base):lower()
  if a == '' or b == '' then return false end
  if a == b then return true end
  local la, lb = #a, #b
  local m = math.min(utf8.utf16Length(a), utf8.utf16Length(b))
  local l, i = 0, 1
  while i <= la and i <= lb do
    local lenA = charLenAt(a, i)
    local lenB = charLenAt(b, i)
    if lenA ~= lenB or a:sub(i, i + lenA - 1) ~= b:sub(i, i + lenB - 1) then break end
    l = l + utf8.utf16Length(a:sub(i, i + lenA - 1))
    i = i + lenA
  end
  return (l == m and m >= 3) or (l >= 4 and m - l <= 3)
end

function M.matchTargetByStem(text, deps)
  local trimmed = trim(text)
  if trimmed == '' then return nil end
  local ends, words = {}, {}
  local pos = 1
  while true do
    local ws, we = trimmed:find('%S+', pos)
    if not ws then break end
    words[#words + 1] = trimmed:sub(ws, we)
    ends[#ends + 1] = we
    pos = we + 1
  end
  local bestN = 0
  for _, o in ipairs(listObjects(deps)) do
    if type(o) == 'table' and type(o.desc) == 'string' then
      local desc = trim(o.desc)
      if desc ~= '' then
        local descWords = {}
        for w in desc:gmatch('%S+') do descWords[#descWords + 1] = w end
        local n = #descWords
        if n > 0 and #words > n and n > bestN then
          local ok = true
          for i = 1, n do
            if not M.wordsMatch(words[i], descWords[i]) then ok = false break end
          end
          if ok then bestN = n end
        end
      end
    end
  end
  if bestN == 0 then return nil end
  local endPos = ends[bestN]
  local target = trimmed:sub(1, endPos)
  local content = trim(trimmed:sub(endPos + 1))
  if content == '' then return nil end
  return { target = target, content = content }
end

local function pickTargetImpl(text, preferCase, allowSingleWordFallback, deps)
  local trimmed = trim(text)
  if trimmed == '' then return { error = 'missing' } end
  local st = splitFirstToken(trimmed)
  local first, after = st.first, st.after

  local explicit = findExplicitObjectToken(first)
  if explicit then
    if after == '' then return { error = 'missing' } end
    return { target = explicit, content = after }
  end

  local pool = M.buildPhrasePool(deps, preferCase)
  local lower = trimmed:lower()
  local best = nil
  for _, entry in ipairs(pool) do
    if lower:sub(1, #entry.key) == entry.key then
      local boundaryOk = true
      if #trimmed > entry.len then
        local nextCh = trimmed:sub(entry.len + 1, entry.len + 1)
        if not nextCh:match('%s') then boundaryOk = false end
      end
      if boundaryOk then
        if not best or entry.len > best.len or (entry.len == best.len and entry.prefer and not best.prefer) then
          best = entry
        end
      end
    end
  end

  if best then
    local content = trim(trimmed:sub(best.len + 1))
    if content == '' then return { error = 'missing' } end
    return { target = trimmed:sub(1, best.len), content = content }
  end

  local stem = M.matchTargetByStem(trimmed, deps)
  if stem then return stem end

  if after == '' then return { error = 'missing' } end
  return { target = first, content = after }
end

M.pickTarget = pickTargetImpl

local function refuse(msg)
  return { kind = 'refuse', message = msg }
end

function M.decideSend(argsText, mode, deps)
  deps = deps or {}
  local profile = deps.profile or arkProfile
  local codec = deps.codec or getDefaultCodec()
  local locale = profile.locale or 'pl'
  local trimmedArgs = trim(argsText)
  if trimmedArgs == '' then return refuse(M.NO_CONTENT_MSG) end

  local carrierToken, restText
  local c0 = trimmedArgs:sub(1, 1)
  if c0 == "'" or c0 == '"' then
    carrierToken = c0
    restText = trim(trimmedArgs:sub(2))
  else
    local first = trimmedArgs:match('^(%S+)') or ''
    carrierToken = first
    restText = trim(trimmedArgs:sub(#first + 1))
  end

  local cc = coreSend.checkCarrier(profile, carrierToken)
  if not cc.ok then
    return refuse(translateOr('error.unknownCarrier',
      { token = carrierToken, valid = table.concat(profile.carrierCommands, ' ') },
      locale, 'Nieznana komenda mowy.'))
  end
  local carrier = cc.carrier

  local adverb, recipient, text = nil, nil, ''
  local tokens = {}
  for t in restText:gmatch('%S+') do tokens[#tokens + 1] = t end
  local function joinFrom(arr, startIdx)
    local parts = {}
    for i = startIdx, #arr do parts[#parts + 1] = arr[i] end
    return table.concat(parts, ' ')
  end

  if carrier == 'szepnij' then
    local picked = pickTargetImpl(restText, 'Celownik', true, deps)
    if picked.error then return refuse(M.TARGET_REFUSAL_MSG) end
    recipient = picked.target
    text = picked.content
  elseif carrier == 'powiedz' or carrier == "'" then
    if tokens[1] and tokens[1]:lower() == 'do' then
      local afterDo = joinFrom(tokens, 2)
      local picked = pickTargetImpl(afterDo, 'Dopelniacz', true, deps)
      if picked.error then return refuse(M.TARGET_REFUSAL_MSG) end
      recipient = 'do ' .. picked.target
      text = picked.content
    else
      text = restText
      if text == '' then return refuse(M.NO_CONTENT_MSG) end
    end
  elseif carrier == 'krzyknij' then
    text = restText
    if text == '' then return refuse(M.NO_CONTENT_MSG) end
  elseif carrier == 'ppowiedz' or carrier == '"' then
    local t1 = tokens[1] and tokens[1]:lower() or nil
    local t2 = tokens[2] and tokens[2]:lower() or nil
    local k = (t1 == 'do') and 0 or ((t2 == 'do') and 1 or -1)
    if k == 0 or k == 1 then
      adverb = (k == 1) and tokens[1] or nil
      local afterDo = joinFrom(tokens, k + 2)
      local picked = pickTargetImpl(afterDo, 'Dopelniacz', true, deps)
      if picked.error then return refuse(M.TARGET_REFUSAL_MSG) end
      recipient = 'do ' .. picked.target
      text = picked.content
    else
      text = restText
      if text == '' then return refuse(M.NO_CONTENT_MSG) end
    end
  elseif carrier == 'pkrzyknij' then
    if #tokens < 2 then return refuse(M.NO_CONTENT_MSG) end
    adverb = tokens[1]
    text = joinFrom(tokens, 2)
    if adverb == nil or text == '' then return refuse(M.NO_CONTENT_MSG) end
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
