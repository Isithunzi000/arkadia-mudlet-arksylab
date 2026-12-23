-- Binary frame (SPEC-FRAME sec. 2): 3-byte header, open mode (plaintext + CRC-8/SMBUS)
-- and keyed mode (12-byte nonce + ChaCha20-Poly1305, header as additional authenticated data).
-- Byte sequences are Lua binary strings. Errors use Lua error() like JS throw.

local crypto = require("arksylab.crypto")
local genData = require("arksylab.gen_data")
local XT = {}
for i = 0, 255 do
  XT[i] = {}
  for j = 0, 255 do
    local r, a, b, p = 0, i, j, 1
    for _ = 1, 8 do
      local ab, bb = a % 2, b % 2
      if ab ~= bb then r = r + p end
      a = (a - ab) / 2
      b = (b - bb) / 2
      p = p * 2
    end
    XT[i][j] = r
  end
end

local M = {}
local floor = math.floor
local byte, char = string.byte, string.char

local fc = genData.frame
M.FRAME_VERSION = fc.version
M.DIALECT_COUNT = fc.dialectCount
M.CRC8_POLY = fc.crc8Poly
M.MAX_WIRE_CHARS = fc.maxWireChars
M.MAX_FRAME_BYTES = fc.maxFrameBytes

local GROUPS = floor((M.MAX_WIRE_CHARS + 1) / 9)
assert(GROUPS * 3 == M.MAX_FRAME_BYTES, "capacity constant mismatch")
assert(GROUPS * 3 - 4 == fc.maxContentOpen and GROUPS * 3 - 31 == fc.maxContentKeyed, "capacity content mismatch")

local HEADER_BYTES = 3
local CRC_BYTES = 1
local NONCE_BYTES = 12
local TAG_BYTES = 16

local CRC_TABLE = {}
for i = 0, 255 do
  local crc = i
  for _ = 1, 8 do
    if crc >= 128 then
      crc = XT[(crc - 128) * 2][M.CRC8_POLY]
    else
      crc = crc * 2
    end
  end
  CRC_TABLE[i + 1] = crc
end

function M.crc8(bytes)
  assert(type(bytes) == "string", "crc8 expects a binary string")
  local crc = 0
  for i = 1, #bytes do
    local b = byte(bytes, i)
    crc = CRC_TABLE[XT[crc][b] + 1]
  end
  return crc
end

function M.maxContentBytes(mode)
  if mode == "open" then return GROUPS * 3 - HEADER_BYTES - CRC_BYTES end
  if mode == "keyed" then return GROUPS * 3 - HEADER_BYTES - NONCE_BYTES - TAG_BYTES end
  error("unknown mode: " .. tostring(mode), 2)
end

local defaultRngImpl = nil

function M.setDefaultRng(fn)
  assert(fn == nil or type(fn) == "function", "default rng must be a function or nil")
  defaultRngImpl = fn
end

local function defaultRng(n)
  if defaultRngImpl ~= nil then return defaultRngImpl(n) end
  local f = io.open("/dev/urandom", "rb")
  if not f then
    error("no default CSPRNG available; pass opts.rng or call frame.setDefaultRng", 3)
  end
  local bytes = f:read(n)
  f:close()
  return bytes
end

local function isInt(v)
  return type(v) == "number" and v % 1 == 0
end

function M.encodeFrame(opts)
  assert(type(opts) == "table", "encodeFrame opts table required")
  local dialectId = opts.dialectId
  if not isInt(dialectId) or dialectId < 0 or dialectId >= M.DIALECT_COUNT then
    error("dialect id out of range: " .. tostring(dialectId), 2)
  end
  local mode = opts.mode
  if mode ~= "open" and mode ~= "keyed" then
    error("unknown mode: " .. tostring(mode), 2)
  end
  local content = opts.content
  if type(content) ~= "string" then error("content must be a binary string", 2) end
  local maxContent = M.maxContentBytes(mode)
  if #content > maxContent then
    error("content too large for " .. mode .. " mode: " .. #content .. " > " .. maxContent, 2)
  end
  local headerByte = M.FRAME_VERSION * 16 + dialectId * 2 + (mode == "keyed" and 1 or 0)
  local bodyLen = (mode == "open") and (#content + CRC_BYTES) or (NONCE_BYTES + #content + TAG_BYTES)
  local header = char(headerByte, floor(bodyLen / 256) % 256, bodyLen % 256)
  local body
  if mode == "open" then
    body = content .. char(M.crc8(content))
  else
    local key = opts.key
    if type(key) ~= "string" or #key == 0 then error("keyed mode requires a key", 2) end
    local rng = opts.rng or defaultRng
    local nonce = rng(NONCE_BYTES)
    if type(nonce) ~= "string" or #nonce ~= NONCE_BYTES then
      error("rng must return " .. NONCE_BYTES .. " bytes", 2)
    end
    local sealed = crypto.chacha20Poly1305Encrypt(key, nonce, content, header)
    body = nonce .. sealed
  end
  return header .. body
end

function M.decodeFrame(frame, opts)
  opts = opts or {}
  if type(frame) ~= "string" or #frame < HEADER_BYTES then return nil end
  local b0, b1, b2 = byte(frame, 1, 3)
  local version = floor(b0 / 16)
  if version ~= M.FRAME_VERSION then return nil end
  local dialectId = floor(b0 / 2) % 8
  local keyed = (b0 % 2) == 1
  local bodyLen = b1 * 256 + b2
  if #frame ~= HEADER_BYTES + bodyLen then return nil end
  local header = frame:sub(1, HEADER_BYTES)
  local body = frame:sub(HEADER_BYTES + 1)
  if not keyed then
    if bodyLen < CRC_BYTES then return nil end
    local content = body:sub(1, bodyLen - CRC_BYTES)
    if M.crc8(content) ~= byte(body, bodyLen) then return nil end
    return { version = version, dialectId = dialectId, mode = "open", content = content }
  end
  local key = opts.key
  if type(key) ~= "string" or #key == 0 then return nil end
  if bodyLen < NONCE_BYTES + TAG_BYTES then return nil end
  local nonce = body:sub(1, NONCE_BYTES)
  local sealed = body:sub(NONCE_BYTES + 1)
  local content = crypto.chacha20Poly1305Decrypt(key, nonce, sealed, header)
  if content == nil then return nil end
  return { version = version, dialectId = dialectId, mode = "keyed", content = content }
end

return M
