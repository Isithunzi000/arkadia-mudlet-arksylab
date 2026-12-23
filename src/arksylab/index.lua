-- ArkSylab codec facade (pure protocol logic only, zero client I/O).
-- Port of arksylab-js packages/arksylab-js/src/index.js for Lua 5.1.
-- Call methods with dot syntax: codec.encodeForSend(text, opts), codec.processLine(line, opts).

local frameMod = require("arksylab.frame")
local syllMod = require("arksylab.syllables")
local detectMod = require("arksylab.detect")
local utf8 = require("arksylab.utf8")

local M = {}
local SCORE_THRESHOLD = 0.8

function M.buildSpeechMarker(profile, mode, dialectId, tables)
  local fallback = (mode == "keyed") and profile.markers.keyed or profile.markers.open
  local tab = nil
  if type(dialectId) == "number" and dialectId % 1 == 0 and tables and tables.byId then
    tab = tables.byId[dialectId]
  end
  if not tab or type(tab.key) ~= "string" then return fallback end
  local names = profile.dialectNames or {}
  local name = names[tab.key] or tab.key
  local keyed = (mode == "keyed")
  if profile.locale == "pl" then
    return keyed and ("w ArkSylab dialekt " .. name .. " (haslo):") or ("w ArkSylab dialekt " .. name .. ":")
  end
  return keyed and ("in ArkSylab dialect " .. name .. " (pass):") or ("in ArkSylab dialect " .. name .. ":")
end

local function orderedTables(tables, defaultDialectId)
  local out, used = {}, {}
  if type(defaultDialectId) == "number" and defaultDialectId % 1 == 0 and tables.byId[defaultDialectId] ~= nil then
    out[#out + 1] = tables.byId[defaultDialectId]
    used[defaultDialectId] = true
  end
  for i = 0, 7 do
    if not used[i] and tables.byId[i] ~= nil then out[#out + 1] = tables.byId[i] end
  end
  return out
end

function M.createCodec(opts)
  if not opts or not opts.tables or not opts.profile then
    error("tables and profile are required", 2)
  end
  local tables = opts.tables
  local profile = opts.profile

  local function decodePayloadImpl(payload, o)
    o = o or {}
    local key = o.key
    local defaultDialectId = o.defaultDialectId
    local normalized = detectMod.normalizePayload(payload)
    if detectMod.candidateScore(normalized, tables.union) < SCORE_THRESHOLD then return nil end
    local candidates = detectMod.extractFrameCandidates(normalized, tables)
    local tryTables = orderedTables(tables, defaultDialectId)
    for _, cand in ipairs(candidates) do
      for _, tab in ipairs(tryTables) do
        local ok, decoded = pcall(syllMod.syllablesToBytes, cand.frameText, tab)
        if ok and decoded then
          local fr = frameMod.decodeFrame(decoded.bytes, { key = key })
          if fr ~= nil and fr.dialectId == tab.id then
            return {
              text = utf8.decodeLossy(fr.content),
              mode = fr.mode,
              dialectId = fr.dialectId,
              skipTokens = cand.skipTokens,
            }
          end
        end
      end
    end
    return nil
  end

  local codec = {}
  codec.tables = tables
  codec.profile = profile
  codec.maxContentBytes = frameMod.maxContentBytes

  codec.buildSpeechMarker = function(mode, dialectId)
    return M.buildSpeechMarker(profile, mode, dialectId, tables)
  end

  codec.encodeForSend = function(text, o)
    o = o or {}
    assert(type(text) == "string", "text must be a string")
    local mode = o.mode
    local dialectId = (o.dialectId ~= nil) and o.dialectId or 0
    local fr = frameMod.encodeFrame({
      dialectId = dialectId, mode = mode, content = text, key = o.key, rng = o.rng,
    })
    local tab = tables.byId[dialectId]
    local wire = syllMod.bytesToSyllables(fr, tab)
    if #wire > profile.maxWireChars then
      error("wire too large: " .. #wire .. " > " .. profile.maxWireChars, 2)
    end
    return { wire = wire, frame = fr, dialectId = dialectId, mode = mode }
  end

  codec.decodePayload = function(payload, o)
    return decodePayloadImpl(payload, o)
  end

  codec.processLine = function(line, o)
    o = o or {}
    local clean = tostring(line):gsub("[\r\n]", "")
    clean = tostring(clean)
    local m = detectMod.matchSpeakingLine(clean)
    if not m then return { matched = false } end
    local decoded = decodePayloadImpl(m.payload, { key = o.key, defaultDialectId = o.defaultDialectId })
    if not decoded then return { matched = false } end
    local prefix = clean:sub(1, #clean - #m.payload)
    local marker = M.buildSpeechMarker(profile, decoded.mode, decoded.dialectId, tables)
    return {
      matched = true,
      line = prefix .. marker .. " " .. decoded.text,
      mode = decoded.mode,
      dialectId = decoded.dialectId,
      content = decoded.text,
      skipTokens = decoded.skipTokens,
    }
  end

  return codec
end

return M
