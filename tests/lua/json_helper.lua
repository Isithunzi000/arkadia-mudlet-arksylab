-- Minimal deterministic JSON encoder for pure Lua 5.1 test cross-checks.
local M = {}
M.NULL = setmetatable({}, { __tostring = function() return "json.NULL" end })

local ESCAPE = {
  ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
  ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function encodeString(s)
  return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
    return ESCAPE[c] or string.format("\\u%04x", string.byte(c))
  end) .. '"'
end

local function isArray(t)
  local n = #t
  if n == 0 then return false end
  for k, _ in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then
      return false
    end
  end
  return true
end

function M.encode(v)
  if v == M.NULL then return "null" end
  local tv = type(v)
  if tv == "nil" then return "null" end
  if tv == "boolean" then return v and "true" or "false" end
  if tv == "number" then
    if v % 1 == 0 and math.abs(v) < 2 ^ 53 then
      return string.format("%d", v)
    end
    return string.format("%.17g", v)
  end
  if tv == "string" then return encodeString(v) end
  if tv == "table" then
    if isArray(v) then
      local parts = {}
      for i = 1, #v do parts[i] = M.encode(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for _, ks in ipairs(keys) do
      local val = v[ks]
      if val == nil then
        for k2, v2 in pairs(v) do
          if tostring(k2) == ks then val = v2 break end
        end
      end
      parts[#parts + 1] = encodeString(ks) .. ":" .. M.encode(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  error("cannot encode type " .. tv)
end


local function encodeUtf8Cp(cp)
  if cp <= 0x7F then return string.char(cp) end
  if cp <= 0x7FF then
    return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
  end
  if cp <= 0xFFFF then
    return string.char(0xE0 + math.floor(cp / 4096), 0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
  end
  return string.char(0xF0 + math.floor(cp / 262144), 0x80 + (math.floor(cp / 4096) % 64),
    0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
end

function M.decode(text)
  if type(text) ~= "string" then
    return nil, "json input must be a string"
  end
  local ok, result = pcall(function()
    local pos = 1
    local n = #text
    local depth = 0

    local function skipWs()
      while pos <= n do
        local c = text:byte(pos)
        if c == 32 or c == 9 or c == 10 or c == 13 then pos = pos + 1 else break end
      end
    end

    local parseValue

    local function readHex4()
      local hexs = text:sub(pos, pos + 3)
      if #hexs ~= 4 or not hexs:match("^%x%x%x%x$") then
        error("bad \\u escape at " .. pos, 0)
      end
      pos = pos + 4
      return tonumber(hexs, 16)
    end

    local UNESC = {
      ['"'] = '"', ['\\'] = '\\', ['/'] = '/',
      b = '\b', f = '\f', n = '\n', r = '\r', t = '\t',
    }

    local function parseString()
      if text:sub(pos, pos) ~= '"' then error("expected string at " .. pos, 0) end
      pos = pos + 1
      local parts = {}
      local lastPlain = pos
      while pos <= n do
        local b = text:byte(pos)
        if b == 34 then
          if pos > lastPlain then parts[#parts + 1] = text:sub(lastPlain, pos - 1) end
          pos = pos + 1
          return table.concat(parts)
        elseif b < 32 then
          error("unescaped control char in string at " .. pos, 0)
        elseif b == 92 then
          if pos > lastPlain then parts[#parts + 1] = text:sub(lastPlain, pos - 1) end
          local esc = text:sub(pos + 1, pos + 1)
          pos = pos + 2
          if UNESC[esc] ~= nil then
            parts[#parts + 1] = UNESC[esc]
          elseif esc == "u" then
            local cp = readHex4()
            if cp >= 0xD800 and cp <= 0xDBFF then
              if text:sub(pos, pos + 1) ~= "\\u" then error("missing low surrogate", 0) end
              pos = pos + 2
              local lo = readHex4()
              if lo < 0xDC00 or lo > 0xDFFF then error("invalid low surrogate", 0) end
              cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
            elseif cp >= 0xDC00 and cp <= 0xDFFF then
              error("unexpected low surrogate", 0)
            end
            parts[#parts + 1] = encodeUtf8Cp(cp)
          else
            error("invalid escape " .. tostring(esc), 0)
          end
          lastPlain = pos
        else
          pos = pos + 1
        end
      end
      error("unterminated string", 0)
    end

    local function parseNumber()
      local start = pos
      if text:sub(pos, pos) == "-" then pos = pos + 1 end
      local ch = text:sub(pos, pos)
      if ch == "0" then
        pos = pos + 1
        if text:sub(pos, pos):match("^%d$") then error("leading zero in number", 0) end
      elseif ch:match("^[1-9]$") then
        pos = pos + 1
        while text:sub(pos, pos):match("^%d$") do pos = pos + 1 end
      else
        error("bad number at " .. start, 0)
      end
      if text:sub(pos, pos) == "." then
        pos = pos + 1
        if not text:sub(pos, pos):match("^%d$") then error("missing fraction digits", 0) end
        while text:sub(pos, pos):match("^%d$") do pos = pos + 1 end
      end
      local e = text:sub(pos, pos)
      if e == "e" or e == "E" then
        pos = pos + 1
        local sgn = text:sub(pos, pos)
        if sgn == "+" or sgn == "-" then pos = pos + 1 end
        if not text:sub(pos, pos):match("^%d$") then error("missing exponent digits", 0) end
        while text:sub(pos, pos):match("^%d$") do pos = pos + 1 end
      end
      local val = tonumber(text:sub(start, pos - 1))
      if val == nil then error("number out of range", 0) end
      return val
    end

    local function parseObject()
      pos = pos + 1
      local obj = {}
      skipWs()
      if text:sub(pos, pos) == "}" then pos = pos + 1 return obj end
      while true do
        skipWs()
        if text:sub(pos, pos) ~= '"' then error("object key must be string at " .. pos, 0) end
        local key = parseString()
        skipWs()
        if text:sub(pos, pos) ~= ":" then error("expected colon at " .. pos, 0) end
        pos = pos + 1
        obj[key] = parseValue()
        skipWs()
        local c = text:sub(pos, pos)
        if c == "}" then pos = pos + 1 return obj end
        if c ~= "," then error("expected comma or } at " .. pos, 0) end
        pos = pos + 1
      end
    end

    local function parseArray()
      pos = pos + 1
      local arr = {}
      skipWs()
      if text:sub(pos, pos) == "]" then pos = pos + 1 return arr end
      while true do
        arr[#arr + 1] = parseValue()
        skipWs()
        local c = text:sub(pos, pos)
        if c == "]" then pos = pos + 1 return arr end
        if c ~= "," then error("expected comma or ] at " .. pos, 0) end
        pos = pos + 1
      end
    end

    parseValue = function()
      skipWs()
      local c = text:sub(pos, pos)
      if c == "{" or c == "[" then
        depth = depth + 1
        if depth > 128 then error("max nesting depth exceeded", 0) end
        local v
        if c == "{" then v = parseObject() else v = parseArray() end
        depth = depth - 1
        return v
      elseif c == '"' then
        return parseString()
      elseif text:sub(pos, pos + 3) == "true" then
        pos = pos + 4
        return true
      elseif text:sub(pos, pos + 4) == "false" then
        pos = pos + 5
        return false
      elseif text:sub(pos, pos + 3) == "null" then
        pos = pos + 4
        return M.NULL
      else
        return parseNumber()
      end
    end

    local out = parseValue()
    skipWs()
    if pos <= n then error("trailing garbage at " .. pos, 0) end
    return out
  end)
  if not ok then return nil, tostring(result) end
  return result
end


return M
