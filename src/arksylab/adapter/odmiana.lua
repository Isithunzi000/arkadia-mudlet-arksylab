-- Passive odmien output reader and in-memory LRU cache (port of www odmianaCache.js).
-- Never sends odmien commands, never gags lines, uses zero timers and zero disk writes.

local M = {}

M.ODM_CASE_NAMES = { 'Mianownik', 'Dopelniacz', 'Celownik', 'Biernik', 'Narzednik', 'Miejscownik' }

local floor = math.floor

local function trim(s)
  return (tostring(s):match('^%s*(.-)%s*$'))
end

function M.normalizeOdmianaKey(key)
  return trim(key):lower()
end

function M.createOdmianaCache(capacity)
  local limit = (type(capacity) == 'number' and capacity > 0 and capacity % 1 == 0) and floor(capacity) or 100
  local map = {}
  local order = {} -- oldest first, newest last
  local count = 0

  local function removeFromOrder(k)
    for i = 1, #order do
      if order[i] == k then
        table.remove(order, i)
        return
      end
    end
  end

  local api = { size = 0 }

  function api.get(key)
    local k = M.normalizeOdmianaKey(key)
    local hit = map[k]
    if hit == nil then return nil end
    removeFromOrder(k)
    order[#order + 1] = k
    return hit
  end

  function api.has(key)
    local k = M.normalizeOdmianaKey(key)
    return map[k] ~= nil
  end

  function api.set(key, value)
    local k = M.normalizeOdmianaKey(key)
    if k == '' then return end
    if map[k] == nil then count = count + 1 end
    map[k] = value
    removeFromOrder(k)
    order[#order + 1] = k
    while count > limit do
      local oldest = table.remove(order, 1)
      if oldest == nil then break end
      if map[oldest] ~= nil then
        map[oldest] = nil
        count = count - 1
      end
    end
    api.size = count
  end

  function api.clear()
    map = {}
    order = {}
    count = 0
    api.size = 0
  end

  return api
end

local function copyCases(cases)
  local out = {}
  for k, v in pairs(cases) do out[k] = v end
  return out
end

local function parseKeywords(raw)
  local clean = trim(raw):gsub('%.+$', '')
  local normalized = clean:gsub(',%s*', '\n'):gsub('%s+i%s+', '\n')
  local out = {}
  for part in (normalized .. '\n'):gmatch('(.-)\n') do
    local p = trim(part)
    if p ~= '' then out[#out + 1] = p end
  end
  return out
end

local function matchHeader(clean)
  local best = nil
  local a = clean:match('^(.+) odmienia sie nastepujaco:$')
  if a and (not best or #a > #best) then best = a end
  local b = clean:match('^(.+) odmieniaja sie nastepujaco:$')
  if b and (not best or #b > #best) then best = b end
  return best
end

local function matchCaseLine(clean)
  for _, cn in ipairs(M.ODM_CASE_NAMES) do
    local body = clean:match('^%s*' .. cn .. ': (.+)$')
    if body ~= nil and #body >= 2 then
      local last = body:sub(-1)
      if last == ',' or last == '.' then
        local val = body:sub(1, #body - 1)
        if val ~= '' then return cn, val end
      end
    end
  end
  return nil
end

local function matchKeywordsLine(clean)
  return clean:match('^%s*Rozpoznawane nazwy:%s+(.+)$')
end

function M.createOdmianaReader(deps)
  deps = deps or {}
  local cache = assert(deps.cache, 'odmiana cache required')
  local pending = nil
  local lastEntry = nil
  local committedKeys = {}
  local canAttachKeywords = false
  local destroyed = false

  local function clearTransient()
    pending = nil
    lastEntry = nil
    committedKeys = {}
    canAttachKeywords = false
  end

  local reader = {}

  function reader.handleLine(rawText)
    if destroyed or type(rawText) ~= 'string' then return end
    local clean = rawText:gsub('\r$', '')
    if trim(clean) == '' then return end

    local hm = matchHeader(clean)
    if hm ~= nil then
      clearTransient()
      pending = { headerKey = M.normalizeOdmianaKey(hm), cases = {}, expectedIdx = 1 }
      return
    end

    local km = matchKeywordsLine(clean)
    if km ~= nil then
      if canAttachKeywords and lastEntry then
        local nextEntry = { cases = copyCases(lastEntry.cases), keywords = parseKeywords(km) }
        local setMap = {}
        local keysArr = {}
        for _, k in ipairs(committedKeys) do
          if not setMap[k] then setMap[k] = true; keysArr[#keysArr + 1] = k end
        end
        for _, kw in ipairs(nextEntry.keywords) do
          local nk = M.normalizeOdmianaKey(kw)
          if nk ~= '' and not setMap[nk] then setMap[nk] = true; keysArr[#keysArr + 1] = nk end
        end
        lastEntry = nextEntry
        committedKeys = keysArr
        for _, k in ipairs(committedKeys) do cache.set(k, lastEntry) end
      end
      clearTransient()
      return
    end

    local cn, val = matchCaseLine(clean)
    if cn ~= nil then
      canAttachKeywords = false
      lastEntry = nil
      committedKeys = {}
      if pending then
        if cn == M.ODM_CASE_NAMES[pending.expectedIdx] then
          pending.cases[cn] = trim(val)
          pending.expectedIdx = pending.expectedIdx + 1
          if pending.expectedIdx == 7 then
            local entry = { cases = copyCases(pending.cases), keywords = {} }
            local setMap, keysArr = {}, {}
            local function addKey(k)
              if k ~= '' and not setMap[k] then setMap[k] = true; keysArr[#keysArr + 1] = k end
            end
            addKey(pending.headerKey)
            addKey(M.normalizeOdmianaKey(entry.cases.Mianownik or ''))
            lastEntry = entry
            committedKeys = keysArr
            for _, k in ipairs(committedKeys) do cache.set(k, lastEntry) end
            pending = nil
            canAttachKeywords = true
          end
        else
          pending = nil
        end
      end
      return
    end

    clearTransient()
  end

  function reader.getOdmianaForms(descLower)
    if type(descLower) ~= 'string' then return nil end
    return cache.get(M.normalizeOdmianaKey(descLower))
  end

  function reader.resetForCharacterSwitch()
    clearTransient()
    cache.clear()
  end

  function reader.destroy()
    if destroyed then return end
    destroyed = true
    clearTransient()
    cache.clear()
  end

  return reader
end

function M.odmienTriggerMatches(line)
  if type(line) ~= 'string' then return false end
  if matchHeader(line) ~= nil then return true end
  for _, cn in ipairs(M.ODM_CASE_NAMES) do
    if line:match('^%s*' .. cn .. ': ') then return true end
  end
  if line:find('Rozpoznawane nazwy:', 1, true) ~= nil then return true end
  if line:match('^Odmien%W') or line == 'Odmien' then return true end
  return false
end

return M
