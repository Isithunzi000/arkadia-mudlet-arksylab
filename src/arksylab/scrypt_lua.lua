-- Pure Lua 5.1 scrypt (RFC 7914) executed in bounded slices (fallback B).
-- Usage:
--   local task = create(password, salt, { N = N, r = r, p = p, dkLen = dkLen }, sliceOpts)
--   done, key = task:slice()  -- false, nil until final call returns true, keyBytes
-- V rows are packed binary strings (128*r bytes each), keeping RAM near wire size.
-- Call task:cancel() to drop large working buffers early.

local M = {}
local floor = math.floor
local char, byte, concat = string.char, string.byte, table.concat
local P32 = 4294967296

local XN, AN, POW2, C2

local function initTables()
  if XN then return end
  XN, AN, POW2, C2 = {}, {}, { [0] = 1 }, {}
  for i = 1, 32 do POW2[i] = POW2[i - 1] * 2 end
  for i = 0, 255 do
    local xr, ar = {}, {}
    for j = 0, 255 do
      local rr, andr, a, b, p = 0, 0, i, j, 1
      for _ = 1, 8 do
        local x, y = a % 2, b % 2
        if x ~= y then rr = rr + p end
        if x == 1 and y == 1 then andr = andr + p end
        a = (a - x) * 0.5
        b = (b - y) * 0.5
        p = p * 2
      end
      xr[j] = rr
      ar[j] = andr
    end
    XN[i], AN[i] = xr, ar
  end
  for v = 0, 65535 do C2[v + 1] = char(v % 256, floor(v / 256)) end
end

local function bxor(a, b)
  local a0 = a % 256
  a = (a - a0) * (1 / 256)
  local b0 = b % 256
  b = (b - b0) * (1 / 256)
  local a1 = a % 256
  a = (a - a1) * (1 / 256)
  local b1 = b % 256
  b = (b - b1) * (1 / 256)
  local a2 = a % 256
  local a3 = floor(a * (1 / 256))
  local b2 = b % 256
  local b3 = floor(b * (1 / 256))
  return XN[a3][b3] * 16777216 + XN[a2][b2] * 65536 + XN[a1][b1] * 256 + XN[a0][b0]
end

local function band32(a, b)
  local a0 = a % 256
  a = (a - a0) * (1 / 256)
  local b0 = b % 256
  b = (b - b0) * (1 / 256)
  local a1 = a % 256
  a = (a - a1) * (1 / 256)
  local b1 = b % 256
  b = (b - b1) * (1 / 256)
  local a2 = a % 256
  local a3 = floor(a * (1 / 256))
  local b2 = b % 256
  local b3 = floor(b * (1 / 256))
  return AN[a3][b3] * 16777216 + AN[a2][b2] * 65536 + AN[a1][b1] * 256 + AN[a0][b0]
end

local function rotl(x, n)
  return (x % POW2[32 - n]) * POW2[n] + floor(x / POW2[32 - n])
end

local function add32(a, b)
  local s = a + b
  if s >= P32 then return s - P32 end
  return s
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

local function packBe32(v)
  return char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
end

local function sha256Bin(msg)
  local len = #msg
  local bitlen = len * 8
  local padlen = (56 - (len + 1) % 64) % 64
  local padded = msg .. char(128) .. string.rep("\0", padlen) .. packBe32(floor(bitlen / P32)) .. packBe32(bitlen % P32)
  local h0, h1, h2, h3, h4, h5, h6, h7 =
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
  local w = {}
  for off = 1, #padded, 64 do
    for i = 1, 16 do
      local p = off + (i - 1) * 4
      local a, b, c, d = byte(padded, p, p + 3)
      w[i] = ((a * 256 + b) * 256 + c) * 256 + d
    end
    for i = 17, 64 do
      local x, y = w[i - 15], w[i - 2]
      local s0 = bxor(bxor(rotl(x, 25), rotl(x, 14)), floor(x / 8))
      local s1 = bxor(bxor(rotl(y, 15), rotl(y, 13)), floor(y / 1024))
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % P32
    end
    local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
    for i = 1, 64 do
      local S1 = bxor(bxor(rotl(e, 26), rotl(e, 21)), rotl(e, 7))
      local ch = bxor(band32(e, f), band32(P32 - 1 - e, g))
      local t1 = (h + S1 + ch + K[i] + w[i]) % P32
      local S0 = bxor(bxor(rotl(a, 30), rotl(a, 19)), rotl(a, 10))
      local maj = bxor(bxor(band32(a, b), band32(a, c)), band32(b, c))
      local t2 = (S0 + maj) % P32
      h = g; g = f; f = e; e = (d + t1) % P32
      d = c; c = b; b = a; a = (t1 + t2) % P32
    end
    h0 = (h0 + a) % P32; h1 = (h1 + b) % P32; h2 = (h2 + c) % P32; h3 = (h3 + d) % P32
    h4 = (h4 + e) % P32; h5 = (h5 + f) % P32; h6 = (h6 + g) % P32; h7 = (h7 + h) % P32
  end
  return concat({ packBe32(h0), packBe32(h1), packBe32(h2), packBe32(h3),
                  packBe32(h4), packBe32(h5), packBe32(h6), packBe32(h7) })
end

local function hmacSha256(key, msg)
  if #key > 64 then key = sha256Bin(key) end
  if #key < 64 then key = key .. string.rep("\0", 64 - #key) end
  local ip, op = {}, {}
  for i = 1, 64 do
    local kb = byte(key, i)
    ip[i] = char(bxor(kb, 0x36))
    op[i] = char(bxor(kb, 0x5c))
  end
  return sha256Bin(concat(op) .. sha256Bin(concat(ip) .. msg))
end

local function salsaCore(x0, x1, x2, x3, x4, x5, x6, x7, x8, x9, x10, x11, x12, x13, x14, x15)
  local o0, o1, o2, o3, o4, o5, o6, o7 = x0, x1, x2, x3, x4, x5, x6, x7
  local o8, o9, o10, o11, o12, o13, o14, o15 = x8, x9, x10, x11, x12, x13, x14, x15
  for _ = 1, 4 do
    x4 = bxor(x4, rotl(add32(x0, x12), 7));   x8 = bxor(x8, rotl(add32(x4, x0), 9))
    x12 = bxor(x12, rotl(add32(x8, x4), 13)); x0 = bxor(x0, rotl(add32(x12, x8), 18))
    x9 = bxor(x9, rotl(add32(x5, x1), 7));    x13 = bxor(x13, rotl(add32(x9, x5), 9))
    x1 = bxor(x1, rotl(add32(x13, x9), 13));  x5 = bxor(x5, rotl(add32(x1, x13), 18))
    x14 = bxor(x14, rotl(add32(x10, x6), 7)); x2 = bxor(x2, rotl(add32(x14, x10), 9))
    x6 = bxor(x6, rotl(add32(x2, x14), 13));  x10 = bxor(x10, rotl(add32(x6, x2), 18))
    x3 = bxor(x3, rotl(add32(x15, x11), 7));  x7 = bxor(x7, rotl(add32(x3, x15), 9))
    x11 = bxor(x11, rotl(add32(x7, x3), 13)); x15 = bxor(x15, rotl(add32(x11, x7), 18))

    x1 = bxor(x1, rotl(add32(x0, x3), 7));    x2 = bxor(x2, rotl(add32(x1, x0), 9))
    x3 = bxor(x3, rotl(add32(x2, x1), 13));   x0 = bxor(x0, rotl(add32(x3, x2), 18))
    x6 = bxor(x6, rotl(add32(x5, x4), 7));    x7 = bxor(x7, rotl(add32(x6, x5), 9))
    x4 = bxor(x4, rotl(add32(x7, x6), 13));   x5 = bxor(x5, rotl(add32(x4, x7), 18))
    x11 = bxor(x11, rotl(add32(x10, x9), 7)); x8 = bxor(x8, rotl(add32(x11, x10), 9))
    x9 = bxor(x9, rotl(add32(x8, x11), 13));  x10 = bxor(x10, rotl(add32(x9, x8), 18))
    x12 = bxor(x12, rotl(add32(x15, x14), 7)); x13 = bxor(x13, rotl(add32(x12, x15), 9))
    x14 = bxor(x14, rotl(add32(x13, x12), 13)); x15 = bxor(x15, rotl(add32(x14, x13), 18))
  end
  return add32(x0, o0), add32(x1, o1), add32(x2, o2), add32(x3, o3),
         add32(x4, o4), add32(x5, o5), add32(x6, o6), add32(x7, o7),
         add32(x8, o8), add32(x9, o9), add32(x10, o10), add32(x11, o11),
         add32(x12, o12), add32(x13, o13), add32(x14, o14), add32(x15, o15)
end

local function blockMix(X, Y, r)
  local last = (2 * r - 1) * 16
  local x0, x1, x2, x3, x4, x5, x6, x7 = X[last + 1], X[last + 2], X[last + 3], X[last + 4], X[last + 5], X[last + 6], X[last + 7], X[last + 8]
  local x8, x9, x10, x11, x12, x13, x14, x15 = X[last + 9], X[last + 10], X[last + 11], X[last + 12], X[last + 13], X[last + 14], X[last + 15], X[last + 16]
  for i = 0, 2 * r - 1 do
    local b = i * 16
    x0 = bxor(x0, X[b + 1]); x1 = bxor(x1, X[b + 2]); x2 = bxor(x2, X[b + 3]); x3 = bxor(x3, X[b + 4])
    x4 = bxor(x4, X[b + 5]); x5 = bxor(x5, X[b + 6]); x6 = bxor(x6, X[b + 7]); x7 = bxor(x7, X[b + 8])
    x8 = bxor(x8, X[b + 9]); x9 = bxor(x9, X[b + 10]); x10 = bxor(x10, X[b + 11]); x11 = bxor(x11, X[b + 12])
    x12 = bxor(x12, X[b + 13]); x13 = bxor(x13, X[b + 14]); x14 = bxor(x14, X[b + 15]); x15 = bxor(x15, X[b + 16])
    x0, x1, x2, x3, x4, x5, x6, x7, x8, x9, x10, x11, x12, x13, x14, x15 =
      salsaCore(x0, x1, x2, x3, x4, x5, x6, x7, x8, x9, x10, x11, x12, x13, x14, x15)
    local dest = (i % 2 == 0) and (floor(i / 2) * 16) or ((r + floor(i / 2)) * 16)
    Y[dest + 1] = x0; Y[dest + 2] = x1; Y[dest + 3] = x2; Y[dest + 4] = x3
    Y[dest + 5] = x4; Y[dest + 6] = x5; Y[dest + 7] = x6; Y[dest + 8] = x7
    Y[dest + 9] = x8; Y[dest + 10] = x9; Y[dest + 11] = x10; Y[dest + 12] = x11
    Y[dest + 13] = x12; Y[dest + 14] = x13; Y[dest + 15] = x14; Y[dest + 16] = x15
  end
end

local function packLeWords(words, n)
  local out = {}
  for i = 1, n do
    local w = words[i]
    out[2 * i - 1] = C2[(w % 65536) + 1]
    out[2 * i] = C2[floor(w / 65536) + 1]
  end
  return concat(out)
end

local function unpackLeWords(str, n, out)
  for i = 1, n do
    local p = (i - 1) * 4 + 1
    local a, b, c, d = byte(str, p, p + 3)
    out[i] = ((d * 256 + c) * 256 + b) * 256 + a
  end
end

local function wordsToLeBytes(words, n)
  local out = {}
  for i = 1, n do
    local w = words[i]
    local a = w % 256; local q = (w - a) * (1 / 256)
    local b = q % 256; q = (q - b) * (1 / 256)
    local c = q % 256; local d = (q - c) * (1 / 256)
    out[i] = char(a, b, c, d)
  end
  return concat(out)
end

local function isPowerOfTwo(n)
  if type(n) ~= "number" or n % 1 ~= 0 or n < 2 then return false end
  local x = n
  while x > 1 do
    if x % 2 ~= 0 then return false end
    x = x / 2
  end
  return true
end

local Task = {}
Task.__index = Task

-- sliceOpts: { romixIters = int (default 8), pbBlocks = int (default 2) }.
function M.create(password, salt, params, sliceOpts)
  assert(type(password) == "string" and type(salt) == "string", "password and salt must be strings")
  local N = params and params.N
  local r = params and params.r
  local p = params and params.p
  local dkLen = params and params.dkLen
  assert(isPowerOfTwo(N) and N <= 1048576, "N must be power of two in [2, 1048576]")
  assert(type(r) == "number" and r >= 1 and r % 1 == 0, "r must be integer >= 1")
  assert(type(p) == "number" and p >= 1 and p % 1 == 0, "p must be integer >= 1")
  assert(type(dkLen) == "number" and dkLen >= 1 and dkLen <= 4096 and dkLen % 1 == 0, "invalid dkLen")
  initTables()

  local totalB = 128 * r * p
  local self = setmetatable({
    pw = password,
    salt = salt,
    N = N, r = r, p = p, dkLen = dkLen,
    romixIters = (sliceOpts and sliceOpts.romixIters) or 20,
    pbBlocks = (sliceOpts and sliceOpts.pbBlocks) or 8,
    phase = "init_pbkdf2",
    pbNext = 1,
    pbTotal = floor(totalB / 32),
    bChunks = {},
    V = {},
    pIdx = 1,
    sub = "first",
    rpos = 0,
    outRomix = {},
    dkNext = 1,
    dkTotal = floor((dkLen + 31) / 32),
    dkChunks = {},
    finished = false,
  }, Task)
  assert(self.romixIters >= 1 and self.pbBlocks >= 1, "slice budgets must be >= 1")
  return self
end

function Task:slice()
  if self.finished then return true, self.resultKey end
  local romixUsed, pbUsed = 0, 0

  if self.phase == "init_pbkdf2" then
    local remaining = self.pbTotal - self.pbNext + 1
    local take = math.min(remaining, self.pbBlocks)
    local parts = {}
    for i = 0, take - 1 do
      parts[#parts + 1] = hmacSha256(self.pw, self.salt .. packBe32(self.pbNext + i))
    end
    self.bChunks[#self.bChunks + 1] = concat(parts)
    self.pbNext = self.pbNext + take
    pbUsed = take
    self.lastSliceRomix, self.lastSlicePb = 0, pbUsed
    if self.pbNext > self.pbTotal then
      self.b = concat(self.bChunks)
      self.bChunks = nil
      local nwords = 32 * self.r
      self.X, self.Y, self.T = {}, {}, {}
      unpackLeWords(self.b:sub(1, 128 * self.r), nwords, self.X)
      self.phase = "romix"
      self.sub = "first"
      self.rpos = 0
    end
    return false
  end

  if self.phase == "romix" then
    local r, N = self.r, self.N
    local nwords = 32 * r
    local X, Y = self.X, self.Y
    local budget = self.romixIters
    local romixSpent = 0
    while budget > 0 do
      if self.sub == "first" then
        self.V[self.rpos + 1] = packLeWords(X, nwords)
        blockMix(X, Y, r)
        self.X, self.Y = Y, X
        X, Y = self.X, self.Y
        self.rpos = self.rpos + 1
        budget = budget - 1
        romixSpent = romixSpent + 1
        if self.rpos >= N then
          self.sub = "second"
          self.rpos = 0
        end
      else
        local j = X[(2 * r - 1) * 16 + 1] % N
        unpackLeWords(self.V[j + 1], nwords, self.T)
        local T = self.T
        for k = 1, nwords do X[k] = bxor(X[k], T[k]) end
        blockMix(X, Y, r)
        self.X, self.Y = Y, X
        X, Y = self.X, self.Y
        self.rpos = self.rpos + 1
        budget = budget - 1
        romixSpent = romixSpent + 1
        if self.rpos >= N then
          -- finished ROMix for current p block
          self.outRomix[self.pIdx] = wordsToLeBytes(X, nwords)
          self.V = nil
          self.X, self.Y, self.T = nil, nil, nil
          self.pIdx = self.pIdx + 1
          if self.pIdx > self.p then
            self.bOut = table.concat(self.outRomix)
            self.outRomix = nil
            self.b = nil
            self.phase = "final_pbkdf2"
            break
          end
          local nextX = {}
          unpackLeWords(self.b:sub((self.pIdx - 1) * 128 * r + 1, self.pIdx * 128 * r), nwords, nextX)
          self.X, self.T, self.Y = nextX, {}, {}
          X, Y = self.X, self.Y
          self.V = {}
          self.sub = "first"
          self.rpos = 0
        end
      end
    end
    self.lastSliceRomix, self.lastSlicePb = romixSpent, 0
    return false
  end

  if self.phase == "final_pbkdf2" then
    local remaining = self.dkTotal - self.dkNext + 1
    local take = math.min(remaining, self.pbBlocks)
    local parts = {}
    for i = 0, take - 1 do
      parts[#parts + 1] = hmacSha256(self.pw, self.bOut .. packBe32(self.dkNext + i))
    end
    self.dkChunks[#self.dkChunks + 1] = concat(parts)
    self.dkNext = self.dkNext + take
    pbUsed = take
    self.lastSliceRomix, self.lastSlicePb = 0, pbUsed
    if self.dkNext > self.dkTotal then
      local key = string.sub(concat(self.dkChunks), 1, self.dkLen)
      self.resultKey = key
      self.finished = true
      self.pw, self.salt, self.bOut, self.dkChunks = nil, nil, nil, nil
      return true, key
    end
    return false
  end

  error("unknown scrypt task phase: " .. tostring(self.phase))
end

function Task:cancel()
  self.finished = true
  self.resultKey = nil
  self.pw, self.salt, self.b, self.bOut, self.V = nil, nil, nil, nil, nil
  self.X, self.Y, self.T, self.bChunks, self.dkChunks, self.outRomix = nil, nil, nil, nil, nil, nil
end

function M.scryptSync(password, salt, params)
  local task = M.create(password, salt, params)
  while true do
    local done, key = task:slice()
    if done then return key end
  end
end

return M
