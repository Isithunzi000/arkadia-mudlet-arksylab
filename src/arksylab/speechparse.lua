-- Pure speech frame parser port of arksylab-js src/speechparse.js (Lua 5.1, ASCII).
-- No I/O, no game commands, no timers. All result fields are always strings.

local M = {}

local function trim(s)
  return (tostring(s or ''):match('^%s*(.-)%s*$'))
end

local function tokensOf(restText)
  local out = {}
  for w in trim(restText):gmatch('%S+') do out[#out + 1] = w end
  return out
end

local function hasEntry(list, value)
  if type(list) ~= 'table' then return false end
  local v = tostring(value):lower()
  for _, x in ipairs(list) do
    if tostring(x):lower() == v then return true end
  end
  return false
end

local function lowerBound(adverbs, phrase)
  local lo, hi = 1, #adverbs
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if adverbs[mid] < phrase then lo = mid + 1 else hi = mid end
  end
  return lo
end

function M.matchAdverbPrefix(profile, tokens)
  local list = type(tokens) == 'table' and tokens or {}
  local adverbs = type(profile) == 'table' and type(profile.adverbs) == 'table' and profile.adverbs or {}
  local minLen = (type(profile) == 'table' and type(profile.adverbMinAbbrLength) == 'number') and profile.adverbMinAbbrLength or 3
  local noneToken = type(profile) == 'table' and profile.adverbNoneToken or nil

  for s = math.min(#list, 2), 1, -1 do
    if s == 1 then
      if noneToken ~= nil and list[1] == noneToken then
        return { consumed = 1, phrase = list[1] }
      end
      if #list[1] < minLen then break end
    end
    local parts = {}
    for i = 1, s do parts[#parts + 1] = list[i] end
    local phrase = table.concat(parts, ' ')
    if #adverbs > 0 then
      local i = lowerBound(adverbs, phrase)
      if i <= #adverbs and adverbs[i]:sub(1, #phrase) == phrase then
        return { consumed = s, phrase = phrase }
      end
    end
  end
  return { consumed = 0, phrase = '' }
end

local function makeResult(fields)
  return {
    mode = fields.mode or '',
    carrier = fields.carrier or '',
    adverb = fields.adverb or '',
    text = fields.text or '',
    preferCase = fields.preferCase or '',
    recipientPrefix = fields.recipientPrefix or '',
    token = fields.token or '',
    reason = fields.reason or '',
  }
end

local function refuseNoContent(carrier)
  return makeResult({ mode = 'refuse', carrier = carrier, reason = 'no_content' })
end

local function plain(carrier, adverb, text)
  return makeResult({ mode = 'plain', carrier = carrier, adverb = adverb, text = text })
end

local function target(carrier, adverb, text, preferCase, recipientPrefix)
  return makeResult({
    mode = 'target', carrier = carrier, adverb = adverb, text = text,
    preferCase = preferCase, recipientPrefix = recipientPrefix,
  })
end

local function joinFrom(arr, startIdx)
  local parts = {}
  for i = startIdx, #arr do parts[#parts + 1] = arr[i] end
  return table.concat(parts, ' ')
end

function M.parseSpeechFrame(profile, argsText)
  local trimmedArgs = trim(argsText)
  if trimmedArgs == '' then return refuseNoContent('') end

  local carrierToken, restText
  local c0 = trimmedArgs:sub(1, 1)
  if c0 == "'" or c0 == '"' then
    carrierToken = c0
    restText = trim(trimmedArgs:sub(2))
  else
    local m = trimmedArgs:match('^(%S+)') or ''
    carrierToken = m
    restText = trim(trimmedArgs:sub(#m + 1))
  end

  local cc = require('arksylab.sendcheck').checkCarrier(profile, carrierToken)
  if not cc.ok then
    return makeResult({ mode = 'unknown_carrier', token = carrierToken, reason = 'unknown_carrier' })
  end
  local carrier = cc.carrier
  local c = carrier:lower()
  local tokens = tokensOf(restText)

  if c == 'szepnij' then
    return target(carrier, '', restText, 'Celownik', '')
  end

  if c == 'powiedz' or c == "'" then
    if tokens[1] and tokens[1]:lower() == 'do' then
      return target(carrier, '', joinFrom(tokens, 2), 'Dopelniacz', 'do ')
    end
    if restText == '' then return refuseNoContent(carrier) end
    return plain(carrier, '', restText)
  end

  if c == 'krzyknij' then
    if restText == '' then return refuseNoContent(carrier) end
    return plain(carrier, '', restText)
  end

  local optionalAdverb = hasEntry(profile.adverbOptionalCarriers, c)
  local shoutAdverb = (c == 'pkrzyknij') or (not optionalAdverb and hasEntry(profile.adverbCarriers, c))

  if optionalAdverb or shoutAdverb then
    local m = M.matchAdverbPrefix(profile, tokens)
    if m.consumed > 0 then
      if m.consumed == #tokens then
        if shoutAdverb then return refuseNoContent(carrier) end
        return plain(carrier, '', restText)
      end
      if optionalAdverb and tokens[m.consumed + 1]:lower() == 'do' then
        return target(carrier, m.phrase, joinFrom(tokens, m.consumed + 2), 'Dopelniacz', 'do ')
      end
      return plain(carrier, m.phrase, joinFrom(tokens, m.consumed + 1))
    end
  end

  if restText == '' then return refuseNoContent(carrier) end
  if optionalAdverb and tokens[1] and tokens[1]:lower() == 'do' then
    return target(carrier, '', joinFrom(tokens, 2), 'Dopelniacz', 'do ')
  end
  return plain(carrier, '', restText)
end

return M
