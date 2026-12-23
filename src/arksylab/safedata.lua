-- Safe deterministic Lua data serialization for local per-character settings
-- and native manifest files. Supports only: table, string, boolean, finite integer.
--
-- Reading never executes arbitrary code: a strict token whitelist validates that
-- the text is ONLY a literal table constructor (no parentheses, no identifiers
-- other than return/true/false, no operators or dots outside strings, nesting
-- depth <= 64) and then loadstring runs inside an empty environment.
local M = {}

local floor = math.floor
local fmt = string.format
local MAX_BYTES = 10 * 1024 * 1024
local MAX_DEPTH = 64

local function encodeValue(v, stack, depth)
  local tv = type(v)
  if tv == "string" then
    return fmt("%q", v)
  elseif tv == "boolean" then
    return v and "true" or "false"
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge or v % 1 ~= 0 or math.abs(v) >= 2 ^ 53 then
      return nil, "only integers in range are allowed"
    end
    return string.format("%d", v)
  elseif tv == "table" then
    if getmetatable(v) ~= nil then
      return nil, "metatables are not allowed"
    end
    if depth > MAX_DEPTH then
      return nil, "table nesting too deep"
    end
    if stack[v] then
      return nil, "cycle in data table"
    end
    stack[v] = true
    local skeys, nkeys = {}, {}
    for k in pairs(v) do
      if type(k) == "string" then
        skeys[#skeys + 1] = k
      elseif type(k) == "number" and k % 1 == 0 and math.abs(k) < 2 ^ 53 then
        nkeys[#nkeys + 1] = k
      else
        stack[v] = nil
        return nil, "unsupported table key type"
      end
    end
    table.sort(skeys)
    table.sort(nkeys)
    local parts = {}
    for _, k in ipairs(skeys) do
      local sub, err = encodeValue(v[k], stack, depth + 1)
      if sub == nil then stack[v] = nil return nil, err end
      parts[#parts + 1] = "[" .. fmt("%q", k) .. "]=" .. sub
    end
    for _, k in ipairs(nkeys) do
      local sub, err = encodeValue(v[k], stack, depth + 1)
      if sub == nil then stack[v] = nil return nil, err end
      parts[#parts + 1] = "[" .. string.format("%d", k) .. "]=" .. sub
    end
    stack[v] = nil
    return "{ " .. table.concat(parts, ", ") .. " }"
  end
  return nil, "unsupported value type: " .. tv
end

function M.serialize(value)
  if type(value) ~= "table" then
    return nil, "root value must be a table"
  end
  local body, err = encodeValue(value, {}, 1)
  if body == nil then return nil, err end
  return "return " .. body .. "\n"
end

-- Token whitelist validator. Returns true or false, reason (ASCII strings).
local function validateTokens(src)
  local n = #src
  local i = 1
  local tokenCount = 0
  local depth = 0

  local function fail(msg) return false, msg end

  while i <= n do
    local c = src:sub(i, i)
    if c == " " or c == "\t" or c == "\r" or c == "\n" then
      i = i + 1
    elseif c == '"' or c == "'" then
      local quote = c
      local j = i + 1
      local closed = false
      while j <= n do
        local ch = src:sub(j, j)
        if ch == quote then
          closed = true
          i = j + 1
          break
        elseif ch == "\\" then
          local nxt = src:sub(j + 1, j + 1)
          if nxt == "" then return false, "trailing backslash in string" end
          if nxt:match("%d") then
            local dcount = 0
            local k = j + 1
            while dcount < 3 and src:sub(k, k):match("%d") do
              k = k + 1
              dcount = dcount + 1
            end
            j = k
          else
            j = j + 2
          end
        else
          j = j + 1
        end
      end
      if not closed then return fail("unclosed string literal") end
      tokenCount = tokenCount + 1
      if tokenCount == 1 then return fail("string before return") end
    elseif c == "{" or c == "[" then
      depth = depth + 1
      if depth > MAX_DEPTH then return fail("nesting too deep") end
      tokenCount = tokenCount + 1
      i = i + 1
    elseif c == "}" or c == "]" then
      depth = depth - 1
      if depth < 0 then return fail("unbalanced brackets") end
      tokenCount = tokenCount + 1
      i = i + 1
    elseif c == "=" or c == "," or c == ";" then
      tokenCount = tokenCount + 1
      i = i + 1
    elseif c:match("[A-Za-z_]") then
      local word = src:match("^([A-Za-z_][A-Za-z0-9_]*)", i)
      if tokenCount == 0 then
        if word ~= "return" then return fail("expected return keyword") end
      elseif word ~= "true" and word ~= "false" then
        return fail("identifier not allowed in literal data")
      end
      tokenCount = tokenCount + 1
      i = i + #word
    elseif c:match("%d") or c == "-" then
      local num = src:match("^(%-?%d+)", i)
      if not num then return fail("invalid number token") end
      tokenCount = tokenCount + 1
      i = i + #num
    else
      return fail("forbidden character outside literal: " .. c)
    end
  end

  if tokenCount == 0 then return false, "empty data chunk" end
  if depth ~= 0 then return false, "unbalanced nesting at end" end
  if src:sub(1, 6) ~= "return" then return false, "must start with return" end
  return true
end

function M.loadDataText(text)
  if type(text) ~= "string" then
    return nil, "data must be a string"
  end
  if #text == 0 or #text > MAX_BYTES then
    return nil, "data size out of allowed range"
  end
  local okVal, why = validateTokens(text)
  if not okVal then
    return nil, why
  end
  local chunk, loadErr = loadstring(text, "arksylab_safedata")
  if not chunk then
    return nil, "lua parse failed: " .. tostring(loadErr):sub(1, 80)
  end
  if setfenv then setfenv(chunk, {}) end
  local okRun, result = pcall(chunk)
  if not okRun then
    return nil, "data chunk evaluation failed"
  end
  if type(result) ~= "table" or getmetatable(result) ~= nil then
    return nil, "data root must be a plain table"
  end
  return result
end

return M
