-- Cross-language driver for adapter send and receive vs www JS adapter.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local json = require("json_helper")
local sendMod = require("arksylab.adapter.send")
local recMod = require("arksylab.adapter.receive")
local h = require("test_helpers")
local syll = require("arksylab.syllables")
local idx = require("arksylab.index")
local ark = require("arksylab.profile.arkadia").arkadiaProfile

local tables = syll.loadDefaultDialects()
local codec = idx.createCodec({ tables = tables, profile = ark })

local function stripNull(v)
  if v == json.NULL then return nil end
  if type(v) == "table" then
    local out = {}
    for k, val in pairs(v) do
      local nv = stripNull(val)
      if nv ~= nil then out[k] = nv end
    end
    return out
  end
  return v
end

local function decodeHexJson(hexs)
  local raw = (hexs:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
  local v, err = json.decode(raw)
  assert(v ~= nil, err)
  return stripNull(v)
end

local function unhex(s)
  return (s:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
end

local function hexEncode(s)
  return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

local fin = assert(io.open(inPath, "rb"))
local fout = assert(io.open(outPath, "wb"))
for line in fin:lines() do
  line = line:gsub("\r$", "")
  local op, hexs = line:match("^([^|]+)|(.*)$")
  local d = decodeHexJson(hexs)
  if op == "decideSend" then
    local objs = d.objects or {}
    local formsMap = d.forms or {}
    local sent = {}
    local deps = {
      profile = ark, codec = codec,
      getObjects = function() return objs end,
      getOdmianaForms = function(desc) return formsMap[desc] end,
      hasPassphrase = function() return d.hasPassphrase ~= false end,
      getKey = function() return (d.keyHex and d.keyHex ~= "") and unhex(d.keyHex) or nil end,
      getDialectId = function() return d.dialectId or 0 end,
      sendQuiet = function(c) sent[#sent + 1] = c return true end,
      outputPrint = function() end,
      rng = h.rngSeq(d.rngSeed or 42),
    }
    local res = sendMod.decideSend(d.argsText, d.mode, deps)
    local out = {
      kind = res.kind, message = res.message, command = res.command,
      carrier = res.carrier, text = res.text, adverb = res.adverb, recipient = res.recipient, wire = res.wire,
    }
    fout:write(hexEncode(json.encode(out)), "\n")
  elseif op == "asAshHandler" then
    local sent, printed = {}, {}
    local deps = {
      profile = ark, codec = codec,
      getObjects = function() return d.objects or {} end,
      getOdmianaForms = function() return nil end,
      hasPassphrase = function() return d.hasPassphrase ~= false end,
      getKey = function() return string.rep(string.char(5), 32) end,
      getDialectId = function() return 0 end,
      sendQuiet = function(c) sent[#sent + 1] = c return true end,
      outputPrint = function(t) printed[#printed + 1] = t end,
      rng = h.rngSeq(42),
    }
    local handler = sendMod.createAsAshHandler(deps)
    local r = handler(d.commandInput)
    fout:write(hexEncode(json.encode({ ret = r, sent = sent, printed = printed })), "\n")
  elseif op == "decideSpeechLine" then
    local key = (d.keyHex and d.keyHex ~= "") and unhex(d.keyHex) or nil
    local deps = {
      profile = ark, codec = codec,
      getKey = function() return key end,
      getDialectId = function() return d.dialectId or 0 end,
      getColors = function() return { open = '#35c4ff', keyed = '#b48cff' } end,
      getEcho = d.echo and function() return true end or nil,
    }
    local rawText = unhex(d.lineHex or "")
    local res = recMod.decideSpeechLine(rawText, deps)
    fout:write(hexEncode(json.encode(res)), "\n")
  else
    error("bad op " .. op)
  end
end
fin:close()
fout:close()
