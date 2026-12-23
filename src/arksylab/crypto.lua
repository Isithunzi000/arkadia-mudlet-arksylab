-- Pure Lua 5.1 ChaCha20-Poly1305 (RFC 8439), Poly1305, HMAC-SHA-256 (RFC 4231) and SHA-256.
-- Binary strings represent byte sequences (32-byte key, 12-byte nonce, 16-byte tag).
-- Port of arksylab-js crypto.js without scrypt/deriveKey (key derivation is handled by kdf.lua).

local sha256mod = require("arksylab.sha256")

local M = {}
local floor = math.floor
local byte, char = string.byte, string.char
local concat = table.concat
local P32 = 4294967296

local XT, AT = {}, {}
for i = 0, 255 do
  for j = 0, 255 do
    local xr, ar, a, b, bit = 0, 0, i, j, 1
    for _ = 1, 8 do
      local abit, bbit = a % 2, b % 2
      if abit ~= bbit then xr = xr + bit end
      if abit == 1 and bbit == 1 then ar = ar + bit end
      a = (a - abit) / 2
      b = (b - bbit) / 2
      bit = bit * 2
    end
    XT[i * 256 + j + 1] = xr
    AT[i * 256 + j + 1] = ar
  end
end

local function xor8(a, b) return XT[a * 256 + b + 1] end

local function bxor(a, b)
  local a0, a1, a2, a3 = a % 256, floor(a / 256) % 256, floor(a / 65536) % 256, floor(a / 16777216) % 256
  local b0, b1, b2, b3 = b % 256, floor(b / 256) % 256, floor(b / 65536) % 256, floor(b / 16777216) % 256
  return XT[a3 * 256 + b3 + 1] * 16777216 + XT[a2 * 256 + b2 + 1] * 65536 + XT[a1 * 256 + b1 + 1] * 256 + XT[a0 * 256 + b0 + 1]
end

local function band(a, b)
  local a0, a1, a2, a3 = a % 256, floor(a / 256) % 256, floor(a / 65536) % 256, floor(a / 16777216) % 256
  local b0, b1, b2, b3 = b % 256, floor(b / 256) % 256, floor(b / 65536) % 256, floor(b / 16777216) % 256
  return AT[a3 * 256 + b3 + 1] * 16777216 + AT[a2 * 256 + b2 + 1] * 65536 + AT[a1 * 256 + b1 + 1] * 256 + AT[a0 * 256 + b0 + 1]
end


local D2 = {}
for i = 0, 31 do D2[i] = 2 ^ (32 - i) end
local function rotl(x, n)
  local d = D2[n]
  return (x % d) * (P32 / d) + floor(x / d)
end

local C2 = {}
for v = 0, 65535 do C2[v + 1] = char(v % 256, floor(v / 256)) end

function M.sha256(data)
  return sha256mod.hashBytes(data)
end

function M.hmacSha256(key, data)
  assert(type(key) == "string" and type(data) == "string", "hmacSha256 expects binary strings")
  if #key > 64 then key = sha256mod.hashBytes(key) end
  if #key < 64 then key = key .. string.rep("\0", 64 - #key) end
  local ip, op = {}, {}
  for i = 1, 64 do
    local kb = byte(key, i)
    ip[i] = char(xor8(kb, 0x36))
    op[i] = char(xor8(kb, 0x5c))
  end
  return sha256mod.hashBytes(concat(op) .. sha256mod.hashBytes(concat(ip) .. data))
end

-- Poly1305: 9 limbs of 16 bits (base 2^16). All products exact in IEEE-754 double (< 2^38).
function M.poly1305(msg, key)
  assert(type(msg) == "string", "poly1305 msg must be a string")
  assert(type(key) == "string" and #key == 32, "poly1305 key must be 32 bytes")
  local r = { byte(key, 1, 16) }
  r[4] = band(r[4], 15); r[8] = band(r[8], 15); r[12] = band(r[12], 15); r[16] = band(r[16], 15)
  r[5] = band(r[5], 252); r[9] = band(r[9], 252); r[13] = band(r[13], 252)
  local rl = {}
  for i = 1, 8 do rl[i] = r[2 * i - 1] + r[2 * i] * 256 end
  local P = { 65531, 65535, 65535, 65535, 65535, 65535, 65535, 65535, 3 }
  local h = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  local mlen = #msg
  for off = 1, mlen, 16 do
    local len = math.min(16, mlen - off + 1)
    local nl = {}
    for i = 1, 8 do
      local p = off + 2 * i - 2
      local b0 = (p - off + 1) <= len and byte(msg, p) or 0
      local b1 = (p - off + 2) <= len and byte(msg, p + 1) or 0
      nl[i] = b0 + b1 * 256
    end
    nl[9] = 0
    local bitpos = 8 * len
    local limb9 = floor(bitpos / 16) + 1
    if limb9 == 9 then nl[9] = 2 ^ (bitpos % 16) end
    if limb9 <= 8 then nl[limb9] = nl[limb9] + 2 ^ (bitpos % 16) end
    local hh = {}
    for i = 1, 9 do hh[i] = h[i] + nl[i] end
    local poly = {}
    for i = 1, 17 do poly[i] = 0 end
    for i = 1, 9 do
      local hi = hh[i]
      for j = 1, 8 do
        poly[i + j - 1] = poly[i + j - 1] + hi * rl[j]
      end
    end
    local carry = 0
    for i = 1, 17 do
      local v = poly[i] + carry
      poly[i] = v % 65536
      carry = floor(v / 65536)
    end
    local high9 = floor(poly[9] / 4)
    poly[9] = poly[9] % 4
    poly[1] = poly[1] + high9 * 5
    for i = 10, 17 do
      if poly[i] ~= 0 then poly[i - 9] = poly[i - 9] + poly[i] * 81920; poly[i] = 0 end
    end
    carry = 0
    for i = 1, 9 do
      local v = poly[i] + carry
      poly[i] = v % 65536
      carry = floor(v / 65536)
    end
    if carry > 0 then
      poly[1] = poly[1] + carry * 81920
      carry = 0
      for i = 1, 9 do
        local v = poly[i] + carry
        poly[i] = v % 65536
        carry = floor(v / 65536)
      end
    end
    h = { poly[1], poly[2], poly[3], poly[4], poly[5], poly[6], poly[7], poly[8], poly[9] }
    local ge = true
    for i = 9, 1, -1 do
      if h[i] > P[i] then break end
      if h[i] < P[i] then ge = false; break end
    end
    if ge then
      local b = 0
      for i = 1, 9 do
        local v = h[i] - P[i] - b
        if v < 0 then v = v + 65536; b = 1 else b = 0 end
        h[i] = v
      end
    end
  end
  local out = {}
  local hb = {}
  for i = 1, 8 do hb[2 * i - 1] = h[i] % 256; hb[2 * i] = floor(h[i] / 256) % 256 end
  local c = 0
  for i = 1, 16 do
    local val = hb[i] + byte(key, 16 + i) + c
    out[i] = char(val % 256)
    c = floor(val / 256)
  end
  return concat(out)
end

local function le32_str(s, i)
  local a, b, c, d = byte(s, i, i + 3)
  return ((d * 256 + c) * 256 + b) * 256 + a
end

local function chachaBlock(key, counter, nonce)
  local st = { 0x61707865, 0x3320646e, 0x79622d32, 0x6b206574 }
  for i = 0, 7 do st[5 + i] = le32_str(key, 1 + 4 * i) end
  st[13] = counter % P32
  st[14] = le32_str(nonce, 1); st[15] = le32_str(nonce, 5); st[16] = le32_str(nonce, 9)
  local x = { st[1], st[2], st[3], st[4], st[5], st[6], st[7], st[8],
              st[9], st[10], st[11], st[12], st[13], st[14], st[15], st[16] }
  local function qr(a, b, cc, d)
    x[a] = (x[a] + x[b]) % P32; x[d] = rotl(bxor(x[d], x[a]), 16)
    x[cc] = (x[cc] + x[d]) % P32; x[b] = rotl(bxor(x[b], x[cc]), 12)
    x[a] = (x[a] + x[b]) % P32; x[d] = rotl(bxor(x[d], x[a]), 8)
    x[cc] = (x[cc] + x[d]) % P32; x[b] = rotl(bxor(x[b], x[cc]), 7)
  end
  for _ = 1, 10 do
    qr(1, 5, 9, 13); qr(2, 6, 10, 14); qr(3, 7, 11, 15); qr(4, 8, 12, 16)
    qr(1, 6, 11, 16); qr(2, 7, 12, 13); qr(3, 8, 9, 14); qr(4, 5, 10, 15)
  end
  local bytes = {}
  for i = 1, 16 do
    local v = (x[i] + st[i]) % P32
    bytes[i] = C2[v % 65536 + 1] .. C2[floor(v / 65536) + 1]
  end
  return concat(bytes)
end

local function checkKeyNonce(key, nonce)
  if type(key) ~= "string" or #key ~= 32 then error("key must be a 32-byte binary string", 3) end
  if type(nonce) ~= "string" or #nonce ~= 12 then error("nonce must be a 12-byte binary string", 3) end
end

function M.chacha20(key, nonce, data, counter)
  checkKeyNonce(key, nonce)
  assert(type(data) == "string", "chacha20 data must be a string")
  counter = counter or 0
  if #data == 0 then return "" end
  local out = {}
  for off = 1, #data, 64 do
    local blk = chachaBlock(key, counter, nonce)
    counter = (counter + 1) % P32
    local n = math.min(64, #data - off + 1)
    local b = {}
    for i = 1, n do b[i] = char(xor8(byte(data, off + i - 1), byte(blk, i))) end
    out[#out + 1] = concat(b)
  end
  return concat(out)
end

local function le32Pack(v)
  return C2[v % 65536 + 1] .. C2[floor(v / 65536) + 1]
end

local function aeadMacData(aad, ct)
  local function pad16(n) return string.rep("\0", (16 - n % 16) % 16) end
  local al, cl = #aad, #ct
  return aad .. pad16(al) .. ct .. pad16(cl)
       .. le32Pack(al % P32) .. le32Pack(floor(al / P32) % P32)
       .. le32Pack(cl % P32) .. le32Pack(floor(cl / P32) % P32)
end

function M.chacha20Poly1305Encrypt(key, nonce, plaintext, aad)
  checkKeyNonce(key, nonce)
  assert(type(plaintext) == "string", "plaintext must be a binary string")
  aad = aad or ""
  assert(type(aad) == "string", "aad must be a binary string")
  local otk = chachaBlock(key, 0, nonce):sub(1, 32)
  local ct = M.chacha20(key, nonce, plaintext, 1)
  local tag = M.poly1305(aeadMacData(aad, ct), otk)
  return ct .. tag
end

function M.chacha20Poly1305Decrypt(key, nonce, ctAndTag, aad)
  checkKeyNonce(key, nonce)
  assert(type(ctAndTag) == "string", "ctAndTag must be a binary string")
  aad = aad or ""
  assert(type(aad) == "string", "aad must be a binary string")
  if #ctAndTag < 16 then return nil end
  local ct = ctAndTag:sub(1, #ctAndTag - 16)
  local tag = ctAndTag:sub(#ctAndTag - 15)
  local otk = chachaBlock(key, 0, nonce):sub(1, 32)
  local expected = M.poly1305(aeadMacData(aad, ct), otk)
  local diff = 0
  for i = 1, 16 do diff = bxor(diff, xor8(byte(tag, i), byte(expected, i))) end
  if diff ~= 0 then return nil end
  return M.chacha20(key, nonce, ct, 1)
end

return M
