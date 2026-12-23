-- Cross-language driver for detect.matchSpeakingLine and utf8.decodeLossy.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local d = require("arksylab.detect")
local u = require("arksylab.utf8")
local json = require("json_helper")

local function hexToBin(hh)
  return (hh:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
end

local fin = assert(io.open(inPath, "rb"))
local fout = assert(io.open(outPath, "wb"))
for line in fin:lines() do
  line = line:gsub("\r$", "")
  local op, hexs = line:match("^([^|]+)|(.*)$")
  local bin = hexToBin(hexs)
  if op == "match" then
    local m = d.matchSpeakingLine(bin)
    if m == nil then fout:write("nil\n") else fout:write(json.encode(m), "\n") end
  elseif op == "utf8" then
    local out = u.decodeLossy(bin)
    fout:write((out:gsub(".", function(c) return string.format("%02x", string.byte(c)) end)), "\n")
  else
    error("bad op " .. tostring(op))
  end
end
fin:close()
fout:close()
