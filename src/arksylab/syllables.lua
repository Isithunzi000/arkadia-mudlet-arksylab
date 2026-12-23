-- 6-bit syllabic alphabet: table loading and bytes <-> syllable packing (SPEC-FRAME sec. 3).
-- Port of arksylab-js packages/arksylab-js/src/syllables.js for Lua 5.1 strings (binary-safe).
-- 6-bit value v maps to table.syllables[v + 1] (Lua arrays are 1-based).

local genData = require("arksylab.gen_data")

local M = { PADDING_INDEX = genData.paddingValue }

local floor = math.floor
local char = string.char
local byte = string.byte
local concat = table.concat

local function copySyllables(src)
  local out = {}
  for i = 1, #src do out[i] = src[i] end
  return out
end

function M.loadDialects(raw)
  assert(type(raw) == "table" and type(raw.dialects) == "table", "dialects table required")
  local byKey, byPlCode, byId = {}, {}, {}
  local count = 0
  for key, d in pairs(raw.dialects) do
    assert(type(d) == "table" and type(d.id) == "number", "invalid dialect entry")
    local id = d.id
    if byId[id] ~= nil then error("duplicate dialect id " .. tostring(id), 2) end
    local syll = copySyllables(d.syllables)
    local entry = { id = id, key = key, plCode = d.plCode, syllables = syll }
    byId[id] = entry
    byKey[key] = entry
    if byPlCode[d.plCode] ~= nil then error("duplicate plCode " .. tostring(d.plCode), 2) end
    byPlCode[d.plCode] = entry
    count = count + 1
  end
  assert(count == 8, "expected 8 dialects, got " .. count)
  for i = 0, 7 do
    if byId[i] == nil then error("missing dialect id " .. i, 2) end
  end
  local union = {}
  local unionList = {}
  for i = 0, 7 do
    for _, syl in ipairs(byId[i].syllables) do
      if not union[syl] then
        union[syl] = true
        unionList[#unionList + 1] = syl
      end
    end
  end
  table.sort(unionList)
  return { byId = byId, byKey = byKey, byPlCode = byPlCode, union = union, unionList = unionList }
end

function M.loadDefaultDialects()
  local raw = { dialects = {} }
  for _, d in ipairs(genData.dialects) do
    raw.dialects[d.key] = { id = d.id, plCode = d.plCode, syllables = d.syllables }
  end
  return M.loadDialects(raw)
end

-- bytes (Lua binary string) -> wire string
function M.bytesToSyllables(bytes, table_)
  assert(type(bytes) == "string", "bytes must be a binary string")
  assert(type(table_) == "table" and type(table_.syllables) == "table", "dialect table required")
  local syll = table_.syllables
  local out = {}
  local sylCount = 0
  local acc = 0
  local bits = 0
  local POW = { [0] = 1, 2, 4, 8, 16, 32, 64 }

  local function push(idx)
    if sylCount > 0 and sylCount % 4 == 0 then
      out[#out + 1] = " "
    end
    out[#out + 1] = syll[idx + 1]
    sylCount = sylCount + 1
  end

  for i = 1, #bytes do
    acc = acc * 256 + byte(bytes, i)
    bits = bits + 8
    while bits >= 6 do
      bits = bits - 6
      local div = POW[bits]
      push(floor(acc / div))
      acc = acc % div
    end
  end
  if bits > 0 then
    local shift = 6 - bits
    local powShift = POW[shift]
    push(acc * powShift + (powShift - 1))
  end
  return concat(out)
end

function M.syllablesToBytes(text, table_)
  assert(type(text) == "string", "text must be a string")
  assert(type(table_) == "table" and type(table_.syllables) == "table", "dialect table required")
  if #text == 0 then return { bytes = "", leftoverBits = 0 } end
  if text:find("  ", 1, true) then error("double space in syllable stream", 2) end
  local lower = text:lower()
  local words = {}
  for w in (lower .. " "):gmatch("(.-) ") do words[#words + 1] = w end
  for i = 1, #words do
    local w = words[i]
    local last = (i == #words)
    local wl = #w
    if wl == 8 then
      -- full group ok
    elseif last and wl % 2 == 0 and wl >= 2 and wl <= 8 then
      -- final partial group ok
    else
      error("bad word length: " .. wl, 2)
    end
  end

  local index = {}
  for i = 1, #table_.syllables do
    index[table_.syllables[i]] = i - 1
  end

  -- Equivalent of JS (lower:split(' ').join('')).match(/.{2}/g) || []:
  -- JS '.' excludes \n, \r and U+2028/U+2029; greedy left-to-right pair extraction.
  local joined = lower:gsub(" ", "")
  local chunks = {}
  local pos = 1
  local jlen = #joined
  while pos <= jlen do
    local b1 = byte(joined, pos)
    local skip1 = (b1 == 10 or b1 == 13)
    local skip2 = false
    if pos + 1 > jlen then
      pos = pos + 1
    else
      local b2 = byte(joined, pos + 1)
      skip2 = (b2 == 10 or b2 == 13)
      if not skip1 and not skip2 then
        local tok = joined:sub(pos, pos + 1)
        local idx = index[tok]
        if idx == nil then error("syllable not in table: " .. tok, 2) end
        chunks[#chunks + 1] = idx
        pos = pos + 2
      else
        pos = pos + 1
      end
    end
  end

  local out = {}
  local acc = 0
  local bits = 0
  for _, c in ipairs(chunks) do
    acc = acc * 64 + c
    bits = bits + 6
    if bits >= 8 then
      local shift = bits - 8
      local div = 2 ^ shift
      out[#out + 1] = char(floor(acc / div))
      acc = acc % div
      bits = bits - 8
    end
  end
  if bits > 4 then error("impossible trailing bit count", 2) end
  if bits > 0 and acc ~= (2 ^ bits - 1) then
    error("padding bits are not all ones", 2)
  end
  return { bytes = concat(out), leftoverBits = bits }
end

return M
