-- Speaking-line recognition, payload normalization and candidate extraction
-- (SPEC-FRAME sec. 4, DECISIONS sec. 6). Port of arksylab-js detect.js for Lua 5.1.
-- Equivalent pattern to JS:
--   /^(?:(?<kto>.{1,120}?) )?(?<verb>mowisz|mowi|szepczesz|szepcze|krzyczysz|krzyczy)\b(?<mid>[^:]{0,200})?: ?(?<payload>.+)$/i

local utf8 = require("arksylab.utf8")

local M = {}

local byte = string.byte
local floor = math.floor
local min = math.min

local VERBS = { "mowisz", "mowi", "szepczesz", "szepcze", "krzyczysz", "krzyczy" }
local SEP_A = string.char(0xE2, 0x80, 0xA8) -- U+2028 LINE SEPARATOR (excluded by JS '.')
local SEP_B = string.char(0xE2, 0x80, 0xA9) -- U+2029 PARAGRAPH SEPARATOR

function M.normalizePayload(text)
  local s = tostring(text):lower()
  return (s:gsub("[^a-z ]+$", ""))
end

local function isWordByte(b)
  if b == nil then return false end
  return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95
end

local function hasLineSeparator(s)
  return s:find(SEP_A, 1, true) ~= nil or s:find(SEP_B, 1, true) ~= nil
end

local function tryAt(clean, lower, vs, kto)
  for _, v in ipairs(VERBS) do
    if lower:sub(vs, vs + #v - 1) == v then
      local p = vs + #v
      if not isWordByte(byte(clean, p)) then
        local colonPos = clean:find(":", p, true)
        if colonPos ~= nil then
          local mid = clean:sub(p, colonPos - 1)
          if utf8.utf16Length(mid) <= 200 then
            local starts = {}
            if byte(clean, colonPos + 1) == 32 then
              starts[1] = colonPos + 2
              starts[2] = colonPos + 1
            else
              starts[1] = colonPos + 1
            end
            for _, ps in ipairs(starts) do
              if ps <= #clean then
                local payload = clean:sub(ps)
                if not hasLineSeparator(payload) then
                  return { kto = kto, verb = v, mid = mid, payload = payload }
                end
              end
            end
          end
        end
      end
    end
  end
  return nil
end

function M.matchSpeakingLine(line)
  local clean = tostring(line):gsub("[\r\n]", "")
  clean = tostring(clean)
  local lower = clean:lower()
  -- Optional non-greedy kto group (1..120 UTF-16 code units followed by a space)
  local maxKl = min(480, #clean)
  for kl = 1, maxKl do
    if byte(clean, kl + 1) == 32 then
      local kto = clean:sub(1, kl)
      local klen16 = utf8.utf16Length(kto)
      if klen16 > 120 then break end
      if not hasLineSeparator(kto) then
        local res = tryAt(clean, lower, kl + 2, kto)
        if res ~= nil then return res end
      end
    end
  end
  -- Without optional kto group
  return tryAt(clean, lower, 1, "")
end

local function tokenHits(token, union)
  if type(token) ~= "string" then return nil end
  local n = #token
  if n < 2 or n > 8 or n % 2 ~= 0 then return nil end
  if not token:match("^[a-z]+$") then return nil end
  for i = 1, n, 2 do
    if not union[token:sub(i, i + 1)] then return nil end
  end
  return n / 2
end

local function nonEmptyTokens(payload)
  local tokens = {}
  for t in payload:gmatch("[^ ]+") do tokens[#tokens + 1] = t end
  return tokens
end

function M.candidateScore(payload, union)
  local tokens = nonEmptyTokens(payload)
  local hits, total = 0, 0
  for _, tok in ipairs(tokens) do
    local h = tokenHits(tok, union)
    if h == nil then total = total + 1
    else hits = hits + h; total = total + h end
  end
  if total == 0 then return 0 end
  return hits / total
end

local MAX_SKIP_TOKENS = 8

function M.extractFrameCandidates(payload, tables)
  local tokens = nonEmptyTokens(payload)
  local out = {}
  local limit = min(MAX_SKIP_TOKENS, #tokens - 1)
  for skip = 0, limit do
    local rest = {}
    for i = skip + 1, #tokens do rest[#rest + 1] = tokens[i] end
    if #rest > 0 then
      local shapeOk = true
      for i = 1, #rest do
        local tok = rest[i]
        local h = tokenHits(tok, tables.union)
        if h == nil or (i < #rest and #tok ~= 8) then
          shapeOk = false
          break
        end
      end
      if shapeOk then
        out[#out + 1] = { skipTokens = skip, frameText = table.concat(rest, " ") }
      end
    end
  end
  return out
end

return M
