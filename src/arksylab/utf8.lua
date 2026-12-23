-- Pure Lua 5.1 UTF-8 helpers: WHATWG lossy decoder (TextDecoder('utf-8', {fatal:false}))
-- and UTF-16 code unit length (matching JS string length semantics).

local M = {}
local byte, char = string.byte, string.char
local concat = table.concat

local FFFD = char(0xEF, 0xBF, 0xBD)

local function encodeCp(cp)
  if cp <= 0x7F then
    return char(cp)
  elseif cp <= 0x7FF then
    return char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
  elseif cp <= 0xFFFF then
    return char(0xE0 + math.floor(cp / 4096), 0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
  else
    return char(0xF0 + math.floor(cp / 262144), 0x80 + (math.floor(cp / 4096) % 64),
      0x80 + (math.floor(cp / 64) % 64), 0x80 + (cp % 64))
  end
end

function M.decodeLossy(bytes)
  if type(bytes) ~= "string" then error("utf8.decodeLossy expects a binary string", 2) end
  if bytes:sub(1, 3) == "\239\187\191" then bytes = bytes:sub(4) end
  local n = #bytes
  local out = {}
  local bytesNeeded = 0
  local bytesSeen = 0
  local codePoint = 0
  local lowerB = 0x80
  local upperB = 0xBF

  local i = 1
  while i <= n do
    local b = byte(bytes, i)
    if bytesNeeded == 0 then
      i = i + 1
      if b <= 0x7F then
        out[#out + 1] = char(b)
      elseif b >= 0xC2 and b <= 0xDF then
        bytesNeeded = 1; bytesSeen = 0; codePoint = b % 32
        lowerB = 0x80; upperB = 0xBF
      elseif b >= 0xE0 and b <= 0xEF then
        bytesNeeded = 2; bytesSeen = 0; codePoint = b % 16
        lowerB = (b == 0xE0) and 0xA0 or 0x80
        upperB = (b == 0xED) and 0x9F or 0xBF
      elseif b >= 0xF0 and b <= 0xF4 then
        bytesNeeded = 3; bytesSeen = 0; codePoint = b % 8
        lowerB = (b == 0xF0) and 0x90 or 0x80
        upperB = (b == 0xF4) and 0x8F or 0xBF
      else
        out[#out + 1] = FFFD
      end
    else
      if b < lowerB or b > upperB then
        bytesNeeded = 0; bytesSeen = 0; codePoint = 0; lowerB = 0x80; upperB = 0xBF
        out[#out + 1] = FFFD
        -- reprocess byte b as a fresh start byte (do not advance i)
      else
        i = i + 1
        lowerB = 0x80; upperB = 0xBF
        codePoint = codePoint * 64 + (b % 64)
        bytesSeen = bytesSeen + 1
        if bytesSeen == bytesNeeded then
          out[#out + 1] = encodeCp(codePoint)
          bytesNeeded = 0; bytesSeen = 0; codePoint = 0
        end
      end
    end
  end
  if bytesNeeded > 0 then out[#out + 1] = FFFD end
  return concat(out)
end

-- Number of UTF-16 code units (like JavaScript String.prototype.length).
function M.utf16Length(s)
  local units = 0
  local i = 1
  local n = #s
  while i <= n do
    local b = byte(s, i)
    if b < 0x80 then
      i = i + 1; units = units + 1
    elseif b < 0xE0 and i + 1 <= n then
      i = i + 2; units = units + 1
    elseif b < 0xF0 and i + 2 <= n then
      i = i + 3; units = units + 1
    elseif i + 3 <= n then
      i = i + 4; units = units + 2
    else
      i = i + 1; units = units + 1
    end
  end
  return units
end

return M
