-- Passive room objects store fed only by GMCP Objects.Nums / Objects.Data.
-- Zero game commands, zero GMCP requests, zero timers and zero polling: the client or
-- an event bridge calls handleGmcp(packageName, payload) when packets arrive anyway.

local M = {}

local function copyList(list)
  local out = {}
  for i = 1, #list do out[i] = list[i] end
  return out
end

function M.createObjectsStore(opts)
  opts = opts or {}
  local haveNums = false
  local present = {}  -- num -> true (authoritative set from latest Objects.Nums)
  local records = {}  -- num -> partial merged data record
  local cleared = false

  local function handleNums(payload)
    if type(payload) ~= 'table' then return end
    local newPresent = {}
    for _, v in ipairs(payload) do
      local n = tonumber(v)
      if n ~= nil and n >= 0 and n % 1 == 0 then newPresent[n] = true end
    end
    -- Prune records for objects no longer present on the location.
    for num in pairs(records) do
      if not newPresent[num] then records[num] = nil end
    end
    haveNums = true
    present = newPresent
  end

  local function handleData(payload)
    if type(payload) ~= 'table' then return end
    for k, fields in pairs(payload) do
      local num = tonumber(k)
      if num ~= nil and num >= 0 and num % 1 == 0 and type(fields) == 'table' then
        if not haveNums or present[num] then
          local rec = records[num]
          if not rec then
            rec = {}
            records[num] = rec
          end
          for fk, fv in pairs(fields) do
            if fk == 'desc' or fk == 'living' or fk == 'avatar' or fk == 'hp' then
              rec[fk] = fv
            end
          end
          if not haveNums then present[num] = true end
        end
      end
    end
  end

  local store = {}

  function store.handleGmcp(packageName, payload)
    if type(packageName) ~= 'string' then return false end
    local p = packageName:lower()
    if p == 'objects.nums' then
      handleNums(payload)
      return true
    elseif p == 'objects.data' then
      handleData(payload)
      return true
    end
    return false
  end

  function store.list()
    local out = {}
    for num, rec in pairs(records) do
      local isPresent = (not haveNums) or present[num] == true
      if isPresent and rec.avatar ~= true and rec.living ~= false and type(rec.desc) == 'string' and rec.desc ~= '' then
        out[#out + 1] = { num = num, desc = rec.desc }
      end
    end
    table.sort(out, function(a, b) return a.num < b.num end)
    return out
  end

  function store.count()
    local n = 0
    for num in pairs(records) do
      if (not haveNums) or present[num] then n = n + 1 end
    end
    return n
  end

  function store.clear()
    haveNums = false
    present = {}
    records = {}
  end

  return store
end

return M
