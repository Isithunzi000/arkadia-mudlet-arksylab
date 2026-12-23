-- Pure Lua 5.1 SHA-256 (FIPS 180-4) returning lowercase hex string.
-- Uses nibble lookup tables and exact double arithmetic (< 2^53), so it does not
-- depend on bit32/bit libraries and behaves identically on 32-bit and 64-bit Lua.
local M = {}

local floor = math.floor
local char = string.char
local byte = string.byte

local X16, A16 = {}, {}
local function and4(a, b)
  local r, bit = 0, 1
  for _ = 1, 4 do
    local abit = a % 2
    local bbit = b % 2
    if abit == 1 and bbit == 1 then r = r + bit end
    a = floor(a / 2)
    b = floor(b / 2)
    bit = bit * 2
  end
  return r
end

for a = 0, 15 do
  X16[a + 1] = {}
  A16[a + 1] = {}
  for b = 0, 15 do
    local ab, bb = a, b
    local xr, bit = 0, 1
    for _ = 1, 4 do
      if (ab % 2) ~= (bb % 2) then xr = xr + bit end
      ab = floor(ab / 2)
      bb = floor(bb / 2)
      bit = bit * 2
    end
    X16[a + 1][b + 1] = xr
    A16[a + 1][b + 1] = and4(a, b)
  end
end

local P16 = { 1, 16, 256, 4096, 65536, 1048576, 16777216, 268435456 }
local POW2 = { [0] = 1 }
for i = 1, 32 do POW2[i] = POW2[i - 1] * 2 end

local function bxor(a, b)
  local r = 0
  for i = 0, 7 do
    local nx = floor(a / P16[i + 1]) % 16
    local ny = floor(b / P16[i + 1]) % 16
    r = r + X16[nx + 1][ny + 1] * P16[i + 1]
  end
  return r
end

local function band(a, b)
  local r = 0
  for i = 0, 7 do
    local nx = floor(a / P16[i + 1]) % 16
    local ny = floor(b / P16[i + 1]) % 16
    r = r + A16[nx + 1][ny + 1] * P16[i + 1]
  end
  return r
end

local function bnot(a)
  return 4294967295 - a
end

local function shr(a, n)
  return floor(a / POW2[n])
end

local function rotr(a, n)
  return (a % POW2[n]) * POW2[32 - n] + floor(a / POW2[n])
end

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

function M.hashHex(msg)
  assert(type(msg) == "string", "sha256 input must be string")
  local len = #msg
  local bitLen = len * 8
  local blocks = {}
  local nblocks = floor((len + 9 + 63) / 64)
  local total = nblocks * 64
  -- Build padded message in 64-byte blocks without repeated string concatenation.
  local tail = { "\128" }
  local padZeros = (56 - ((len + 1) % 64)) % 64
  tail[#tail + 1] = string.rep("\0", padZeros)
  local hi = floor(bitLen / 4294967296)
  local lo = bitLen % 4294967296
  tail[#tail + 1] = char(
    floor(hi / 16777216) % 256, floor(hi / 65536) % 256, floor(hi / 256) % 256, hi % 256,
    floor(lo / 16777216) % 256, floor(lo / 65536) % 256, floor(lo / 256) % 256, lo % 256
  )
  local padded = msg .. table.concat(tail)
  assert(#padded == total, "padding size mismatch")

  local h0, h1, h2, h3, h4, h5, h6, h7 =
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19

  local w = {}
  for off = 0, #padded - 1, 64 do
    for i = 0, 15 do
      local p = off + i * 4 + 1
      local b1, b2, b3, b4 = byte(padded, p, p + 3)
      w[i] = b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
    end
    for i = 16, 63 do
      local m15 = w[i - 15]
      local m2 = w[i - 2]
      local s0 = bxor(bxor(rotr(m15, 7), rotr(m15, 18)), shr(m15, 3))
      local s1 = bxor(bxor(rotr(m2, 17), rotr(m2, 19)), shr(m2, 10))
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % 4294967296
    end

    local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
    for i = 0, 63 do
      local S1 = bxor(bxor(rotr(e, 6), rotr(e, 11)), rotr(e, 25))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = (h + S1 + ch + K[i + 1] + w[i]) % 4294967296
      local S0 = bxor(bxor(rotr(a, 2), rotr(a, 13)), rotr(a, 22))
      local maj = bxor(bxor(band(a, b), band(a, c)), band(b, c))
      local t2 = (S0 + maj) % 4294967296
      h = g; g = f; f = e
      e = (d + t1) % 4294967296
      d = c; c = b; b = a
      a = (t1 + t2) % 4294967296
    end

    h0 = (h0 + a) % 4294967296; h1 = (h1 + b) % 4294967296
    h2 = (h2 + c) % 4294967296; h3 = (h3 + d) % 4294967296
    h4 = (h4 + e) % 4294967296; h5 = (h5 + f) % 4294967296
    h6 = (h6 + g) % 4294967296; h7 = (h7 + h) % 4294967296
  end

  local words = { h0, h1, h2, h3, h4, h5, h6, h7 }
  local raw = {}
  for i = 1, 8 do
    local v = words[i]
    raw[#raw + 1] = char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
  end
  local hex = (table.concat(raw):gsub(".", function(ch)
    return string.format("%02x", byte(ch))
  end))
  return hex
end

return M
