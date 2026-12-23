-- Cross-language verification driver (Node vs Lua) for pure core modules.
-- Usage: lua cross_core_driver.lua <repoRoot> <inHexFile> <outHexFile>
-- Input line format: op|hex1|hex2|...  Output: hex(result) or NIL per line.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local syll = require("arksylab.syllables")
local crypto = require("arksylab.crypto")
local frame = require("arksylab.frame")
local indexMod = require("arksylab.index")
local json = require("json_helper")
local h = require("test_helpers")

local function hexToBin(hh)
  return (hh:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
end

local function binToHex(b)
  if b == nil then return "NIL" end
  if type(b) == "number" then return "NUM:" .. tostring(b) end
  if type(b) == "boolean" then return b and "BOOL:1" or "BOOL:0" end
  return (b:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local tables = syll.loadDefaultDialects()

local fin = assert(io.open(inPath, "rb"))
local fout = assert(io.open(outPath, "wb"))

for line in fin:lines() do
  line = line:gsub("\r$", "")
  local fields = {}
  for f in (line .. "|"):gmatch("([^|]*)|") do fields[#fields + 1] = f end
  local op = fields[1]
  local outStr
  if op == "bytesToSyll" then
    local tab = tables.byId[tonumber(fields[3])]
    outStr = binToHex(syll.bytesToSyllables(hexToBin(fields[2]), tab))
  elseif op == "sylToBytes" then
    local wire = hexToBin(fields[2])
    local tab = tables.byId[tonumber(fields[3])]
    local ok, res = pcall(syll.syllablesToBytes, wire, tab)
    if ok then outStr = binToHex(res.bytes) .. ":" .. tostring(res.leftoverBits)
    else outStr = "ERR" end
  elseif op == "poly1305" then
    outStr = binToHex(crypto.poly1305(hexToBin(fields[2]), hexToBin(fields[3])))
  elseif op == "chacha20" then
    outStr = binToHex(crypto.chacha20(hexToBin(fields[2]), hexToBin(fields[3]), hexToBin(fields[4]), tonumber(fields[5])))
  elseif op == "aeadEnc" then
    outStr = binToHex(crypto.chacha20Poly1305Encrypt(hexToBin(fields[2]), hexToBin(fields[3]), hexToBin(fields[4]), hexToBin(fields[5])))
  elseif op == "aeadDec" then
    outStr = binToHex(crypto.chacha20Poly1305Decrypt(hexToBin(fields[2]), hexToBin(fields[3]), hexToBin(fields[4]), hexToBin(fields[5])))
  elseif op == "hmac" then
    outStr = binToHex(crypto.hmacSha256(hexToBin(fields[2]), hexToBin(fields[3])))
  elseif op == "crc8" then
    outStr = "NUM:" .. tostring(frame.crc8(hexToBin(fields[2])))
  elseif op == "encodeFrameOpen" then
    outStr = binToHex(frame.encodeFrame({ dialectId = tonumber(fields[2]), mode = "open", content = hexToBin(fields[3]) }))
  elseif op == "decodeFrameOpen" then
    local dec = frame.decodeFrame(hexToBin(fields[2]), {})
    outStr = dec and binToHex(dec.content) or "NIL"
  elseif op == "encodeFrameKeyed" then
    local key = hexToBin(fields[3])
    local nonce = hexToBin(fields[4])
    outStr = binToHex(frame.encodeFrame({
      dialectId = tonumber(fields[2]), mode = "keyed", content = hexToBin(fields[5]),
      key = key, rng = function(n) return nonce end,
    }))
  elseif op == "decodeFrameKeyed" then
    local dec = frame.decodeFrame(hexToBin(fields[2]), { key = hexToBin(fields[3]) })
    outStr = dec and binToHex(dec.content) or "NIL"
  elseif op == "codecDecode" then
    local codec = indexMod.createCodec({ tables = tables, profile = require("arksylab.profile.arkadia").arkadiaProfile })
    local keyHex = fields[3]
    local key = (keyHex ~= "") and hexToBin(keyHex) or nil
    local dec = codec.decodePayload(hexToBin(fields[2]), { key = key })
    if dec == nil then
      outStr = "NIL"
    else
      outStr = (json.encode(dec):gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
    end
  else
    error("unknown op: " .. tostring(op))
  end
  fout:write(outStr, "\n")
end
fin:close()
fout:close()
