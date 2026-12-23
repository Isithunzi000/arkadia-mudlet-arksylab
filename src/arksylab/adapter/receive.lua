-- Pure receive decision for one complete text line without ANSI (port of www receive.js).
-- Returns { action = 'pass' } or { action = 'replace', ... } describing a span replacement.
-- Never touches Mudlet output, echo, triggers, DOM or files. Content stays literal text.

local detectMod = require('arksylab.detect')
local indexMod = require('arksylab.index')
local syllMod = require('arksylab.syllables')
local arkProfile = require('arksylab.profile.arkadia').arkadiaProfile

local M = {}

local cachedTables = nil
local function defaultTables()
  if cachedTables == nil then cachedTables = syllMod.loadDefaultDialects() end
  return cachedTables
end

function M.decideSpeechLine(rawText, deps)
  deps = deps or {}
  local ok, verdict = pcall(function()
    if type(rawText) ~= 'string' or rawText == '' then return { action = 'pass' } end
    local lineText = rawText:gsub('[\r\n]', '')
    if lineText == '' then return { action = 'pass' } end

    local p = deps.profile or arkProfile
    local codec = deps.codec
    if not codec then
      local tables = defaultTables()
      codec = indexMod.createCodec({ tables = tables, profile = p })
    end
    local key = deps.getKey()
    local defaultDialectId = deps.getDialectId()
    local proc = deps.processLineFn or function(t, o) return codec.processLine(t, o) end
    local res = proc(lineText, { key = key, defaultDialectId = defaultDialectId })
    if type(res) ~= 'table' or res.matched ~= true or type(res.line) ~= 'string' or type(res.content) ~= 'string' then
      return { action = 'pass' }
    end
    if res.mode ~= 'open' and res.mode ~= 'keyed' then return { action = 'pass' } end

    local m = detectMod.matchSpeakingLine(lineText)
    if not m then return { action = 'pass' } end
    local startIdx = #lineText - #m.payload
    if startIdx < 0 or startIdx > #lineText then return { action = 'pass' } end

    local marker = indexMod.buildSpeechMarker(p, res.mode, res.dialectId, codec.tables or defaultTables())
    local prefixText = lineText:sub(1, startIdx)
    local expectedFull = prefixText .. marker .. ' ' .. res.content
    if res.line ~= expectedFull or lineText:sub(startIdx + 1) ~= m.payload then return { action = 'pass' } end

    local replacement = marker .. ' ' .. res.content
    local endIdx = #lineText
    if lineText:sub(1, startIdx) .. replacement ~= res.line then return { action = 'pass' } end

    local colors = deps.getColors()
    local colorHex = (res.mode == 'keyed') and colors.keyed or colors.open

    local out = {
      action = 'replace',
      start = startIdx,
      ['end'] = endIdx,
      replacement = replacement,
      prefixText = prefixText,
      marker = marker,
      content = res.content,
      lineText = lineText,
      colorHex = colorHex,
      mode = res.mode,
    }
    if type(deps.getEcho) == 'function' and deps.getEcho() == true then out.alsoRaw = true end
    return out
  end)
  if not ok or type(verdict) ~= 'table' then return { action = 'pass' } end
  return verdict
end

return M
