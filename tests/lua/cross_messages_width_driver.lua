-- Cross-language driver for messages, commands, sendcheck and width reducer parity.
local root, inPath, outPath = ...
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. root .. "/tests/lua/?.lua;" .. package.path

local json = require("json_helper")
local m = require("arksylab.messages")
local c = require("arksylab.commands")
local s = require("arksylab.sendcheck")
local w = require("arksylab.width")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local generic = require("arksylab.profile.generic").genericProfile

local function strictJson(v)
  if v == nil then return "null" end
  local tv = type(v)
  if tv == "number" or tv == "boolean" then return tostring(v) end
  if tv == "string" then return json.encode(v) end
  if tv == "table" then
    -- Treat sequence-like arrays (explicit list) via marker or pure array keys
    local n = #v
    if n > 0 then
      local parts = {}
      for i = 1, n do parts[i] = strictJson(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = json.encode(k) .. ":" .. strictJson(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end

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

local function decodeJson(raw)
  local val, err = json.decode(raw)
  assert(val ~= nil, err)
  return stripNull(val)
end

local profiles = { ark = ark, gen = generic }

local fin = assert(io.open(inPath, "rb"))
local fout = assert(io.open(outPath, "wb"))
for line in fin:lines() do
  line = line:gsub("\r$", "")
  local op, rest = line:match("^([^|]+)|(.*)$")
  if op == "translate" then
    local d = decodeJson(rest)
    local ok, res = pcall(m.translate, d.key, d.params, d.locale)
    if not ok then fout:write('"THROW"\n')
    elseif res == nil then fout:write('"NULL"\n')
    else fout:write(json.encode(res), "\n") end
  elseif op == "plural" then
    local d = decodeJson(rest)
    fout:write(json.encode(m.plural(d.locale, d.n, d.forms)), "\n")
  elseif op == "cmd" then
    local d = decodeJson(rest)
    local fn = c[d.fn]
    local res = fn(d.args)
    fout:write(strictJson(res), "\n")
  elseif op == "send" then
    local d = decodeJson(rest)
    d.args.profile = (d.profileName == "gen") and generic or ark
    local fn = s[d.fn]
    local ok, res = pcall(fn, d.args)
    if not ok then fout:write('"THROW"\n') else fout:write(strictJson(res), "\n") end
  elseif op == "widthRun" then
    local d = decodeJson(rest)
    local prof = profiles[d.profileName] or generic
    local stored = d.stored or {}
    local st = w.createWidthState(prof, stored)
    for _, ev in ipairs(d.events) do
      if ev.payload == json.NULL then ev.payload = nil end
      local r = w.reduceWidth(st, ev)
      st = r.state
      -- Build effects array JSON explicitly (empty -> [])
      local effJson = {}
      for i, eff in ipairs(r.effects) do effJson[i] = strictJson(eff) end
      fout:write('{"state":' .. strictJson(st) .. ',"effects":[' .. table.concat(effJson, ",") .. ']}\n')
    end
  else
    error("bad op " .. tostring(op))
  end
end
fin:close()
fout:close()
