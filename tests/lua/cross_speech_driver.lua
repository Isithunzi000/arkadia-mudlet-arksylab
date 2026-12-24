-- Cross-language driver for speechparse and targetparse vs core JS 1.3.0.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local json = require("json_helper")
local sp = require("arksylab.speechparse")
local tp = require("arksylab.targetparse")
local ark = require("arksylab.profile.arkadia").arkadiaProfile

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
  local raw = (hexs:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
  local d = stripNull(assert(json.decode(raw)))
  local out
  if op == "matchAdverb" then
    out = sp.matchAdverbPrefix(d.profile or ark, d.tokens or {})
  elseif op == "parseFrame" then
    out = sp.parseSpeechFrame(d.profile or ark, d.argsText or "")
  elseif op == "pickTarget" then
    local objs = d.objects or {}
    local odm = d.odmiana or {}
    local deps = {
      getObjects = function() return objs end,
      getOdmianaForms = function(k) return odm[k] end,
    }
    local r = tp.pickTarget(d.text or "", d.preferCase or "Dopelniacz", d.allowSingleWordFallback ~= false, deps, { allowShortcuts = d.allowShortcuts == true })
    out = { target = r.target or json.NULL, content = r.content or json.NULL, error = r.error or json.NULL }
  elseif op == "wordsMatch" then
    out = { strict = tp.wordsMatch(d.a or "", d.b or ""), adj = tp.adjectiveWordsMatch(d.a or "", d.b or "") }
  else
    error("bad op " .. tostring(op))
  end
  fout:write(hexEncode(json.encode(out)), "\n")
end
fin:close()
fout:close()
