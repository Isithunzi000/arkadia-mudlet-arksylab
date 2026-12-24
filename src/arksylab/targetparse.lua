-- Pure recipient parser port of arksylab-js src/targetparse.js (Lua 5.1, ASCII).
-- Uses only deps.getObjects and deps.getOdmianaForms callbacks.
-- Zero game commands, zero GMCP API calls, zero timers.

local M = {}

local CASE_NAMES = { 'Mianownik', 'Dopelniacz', 'Celownik', 'Biernik', 'Narzednik', 'Miejscownik' }
local byte, char = string.byte, string.char

local PL_LOWER = {
  [0x104] = 0x105, [0x106] = 0x107, [0x118] = 0x119, [0x141] = 0x142,
  [0x143] = 0x144, [0xD3] = 0xF3, [0x15A] = 0x15B, [0x179] = 0x17A, [0x17B] = 0x17C,
}

local function trim(s)
  return (tostring(s or ''):match('^%s*(.-)%s*$'))
end

local function tokensOf(s)
  local out = {}
  for w in trim(s):gmatch('%S+') do out[#out + 1] = w end
  return out
end

local function decodeCpAt(s, i)
  local b1 = byte(s, i)
  if b1 < 0x80 then return b1, 1 end
  if b1 < 0xE0 then return (b1 % 32) * 64 + (byte(s, i + 1) % 64), 2 end
  if b1 < 0xF0 then return (b1 % 16) * 4096 + (byte(s, i + 1) % 64) * 64 + (byte(s, i + 2) % 64), 3 end
  return (b1 % 8) * 262144 + (byte(s, i + 1) % 64) * 4096 + (byte(s, i + 2) % 64) * 64 + (byte(s, i + 3) % 64), 4
end

local function encodeCp(cp)
  if cp < 0x80 then return char(cp) end
  if cp < 0x800 then return char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64)) end
  if cp < 0x10000 then
    return char(0xE0 + math.floor(cp / 4096), 0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
  end
  return char(0xF0 + math.floor(cp / 262144), 0x80 + (math.floor(cp / 4096) % 64),
    0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
end

-- Lowercase ASCII and Polish uppercase letters (matches JS toLowerCase on these inputs).
local function lower(s)
  local out = {}
  local i, n = 1, #s
  while i <= n do
    local cp, step = decodeCpAt(s, i)
    local mapped = PL_LOWER[cp]
    if mapped == nil then
      if cp >= 65 and cp <= 90 then mapped = cp + 32 else mapped = cp end
    end
    out[#out + 1] = encodeCp(mapped)
    i = i + step
  end
  return table.concat(out)
end

-- Converts string to a table of UTF-16 code units (surrogate pairs for cp >= 0x10000).
local function utf16Units(s)
  local u = {}
  local i, n = 1, #s
  while i <= n do
    local cp, step = decodeCpAt(s, i)
    if cp <= 0xFFFF then
      u[#u + 1] = cp
    else
      local v = cp - 0x10000
      u[#u + 1] = 0xD800 + math.floor(v / 1024)
      u[#u + 1] = 0xDC00 + (v % 1024)
    end
    i = i + step
  end
  return u
end

local function prefixLengths(a, b)
  local ua, ub = utf16Units(a), utf16Units(b)
  local m = math.min(#ua, #ub)
  local l = 0
  while l < m and ua[l + 1] == ub[l + 1] do l = l + 1 end
  return l, m
end

function M.wordsMatch(typed, base)
  local a = lower(tostring(typed or ''))
  local b = lower(tostring(base or ''))
  if a == '' or b == '' then return false end
  if a == b then return true end
  local l, m = prefixLengths(a, b)
  return (l == m and m >= 3) or (l >= 4 and m - l <= 3)
end

function M.adjectiveWordsMatch(typed, base)
  if M.wordsMatch(typed, base) then return true end
  local a = lower(tostring(typed or ''))
  local b = lower(tostring(base or ''))
  if a == '' or b == '' then return false end
  local l, m = prefixLengths(a, b)
  return l >= 3 and m - l <= 2
end

local function listObjects(deps)
  local out = {}
  if type(deps) ~= 'table' or type(deps.getObjects) ~= 'function' then return out end
  local ok, list = pcall(deps.getObjects)
  if not ok or type(list) ~= 'table' then return out end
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
    local key = lower(t)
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
      add(base, false)
      local forms = (type(deps) == 'table' and type(deps.getOdmianaForms) == 'function') and deps.getOdmianaForms(lower(base)) or nil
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

local function splitFirstToken(text)
  local t = trim(text)
  if t == '' then return { first = '', after = '' } end
  local first = t:match('^(%S+)') or ''
  local after = trim(t:sub(#first + 1))
  return { first = first, after = after }
end

local function findExplicitObjectToken(firstToken, deps, options)
  if type(firstToken) == 'string' and firstToken:match('^ob_%d+$') then return firstToken end
  if type(options) == 'table' and options.allowShortcuts == true
    and firstToken:sub(1, 1) == '@' and #firstToken > 1 then
    local short = lower(firstToken:sub(2))
    for _, o in ipairs(listObjects(deps)) do
      if o.shortcut ~= nil and lower(tostring(o.shortcut)) == short and o.num ~= nil then
        return 'ob_' .. tostring(o.num)
      end
    end
  end
  return nil
end

local function findObjectK(descWords, typedWords)
  local n = #descWords
  local noun = descWords[n]
  local kMax = math.min(n, #typedWords)
  for k = kMax, 1, -1 do
    if M.wordsMatch(typedWords[k], noun) then
      local adji = 1
      local ok = true
      for ti = 1, k - 1 do
        while adji <= n - 1 and not M.adjectiveWordsMatch(typedWords[ti], descWords[adji]) do
          adji = adji + 1
        end
        if adji > n - 1 then ok = false break end
        adji = adji + 1
      end
      if ok then return k end
    end
  end
  return nil
end

local function joinSlice(arr, fromIdx, toIdx)
  local parts = {}
  for i = fromIdx, toIdx do parts[#parts + 1] = arr[i] end
  return table.concat(parts, ' ')
end

local function matchSpanByDesc(trimmed, deps)
  local typedWords = tokensOf(trimmed)
  local bestK, bestSkipped = 0, math.huge
  for _, o in ipairs(listObjects(deps)) do
    if type(o.desc) == 'string' and trim(o.desc) ~= '' then
      local descWords = tokensOf(o.desc)
      local k = findObjectK(descWords, typedWords)
      if k then
        local skipped = #descWords - k
        if k > bestK or (k == bestK and skipped < bestSkipped) then
          bestK = k
          bestSkipped = skipped
        end
      end
    end
  end
  if bestK == 0 then return nil end
  return {
    target = joinSlice(typedWords, 1, bestK),
    content = joinSlice(typedWords, bestK + 1, #typedWords),
  }
end

function M.pickTarget(text, preferCase, allowSingleWordFallback, deps, options)
  local trimmed = trim(text)
  if trimmed == '' then return { error = 'missing' } end
  local st = splitFirstToken(trimmed)

  local explicit = findExplicitObjectToken(st.first, deps, options)
  if explicit then
    if st.after == '' then return { error = 'missing' } end
    return { target = explicit, content = st.after }
  end

  local pool = M.buildPhrasePool(deps, preferCase)
  local low = lower(trimmed)
  local best = nil
  for _, entry in ipairs(pool) do
    if low:sub(1, #entry.key) == entry.key then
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

  local span = matchSpanByDesc(trimmed, deps)
  if span then
    if span.content == '' then return { error = 'missing' } end
    return span
  end

  if st.after == '' then return { error = 'missing' } end
  return { target = st.first, content = st.after }
end

return M
