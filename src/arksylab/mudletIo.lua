-- Mudlet buffer I/O helpers for in-place colored speech replacement and plain output.
-- Uses verified Mudlet 5.0.1 C++ semantics (selectSection + replace + setFgColor on selection):
-- never calls deleteLine, never reorders lines and never parses decoded text as HTML/color codes.

local utf8Mod = require('arksylab.utf8')

local M = {}
local DEFAULT_OPEN_HEX = '#35c4ff'

local function validHex(h)
  return type(h) == 'string' and #h == 7 and h:sub(1, 1) == '#'
    and h:sub(2):match('^%x%x%x%x%x%x$') ~= nil
end

function M.parseHexColor(hex, fallbackHex)
  local use = validHex(hex) and hex or (validHex(fallbackHex) and fallbackHex or DEFAULT_OPEN_HEX)
  local r = tonumber(use:sub(2, 3), 16)
  local g = tonumber(use:sub(4, 5), 16)
  local b = tonumber(use:sub(6, 7), 16)
  return r, g, b
end

local function resolveFn(deps, name)
  if type(deps) == 'table' and type(deps[name]) == 'function' then return deps[name] end
  local g = rawget(_G, name)
  if type(g) == 'function' then return g end
  return nil
end

function M.applySpeechDecision(decision, deps)
  if type(decision) ~= 'table' or decision.action ~= 'replace' then return false end
  if type(decision.lineText) ~= 'string' or type(decision.prefixText) ~= 'string'
      or type(decision.replacement) ~= 'string' then
    return false
  end

  local selFn = resolveFn(deps, 'selectSection')
  local repFn = resolveFn(deps, 'replace')
  local fgFn = resolveFn(deps, 'setFgColor')
  local deselFn = resolveFn(deps, 'deselect')
  if not selFn or not repFn or not fgFn or not deselFn then return false end

  local prefix = decision.prefixText
  local cleanRep = (decision.replacement:gsub('[\r\n]', ' '))
  if cleanRep == '' then return false end
  local r, g, b = M.parseHexColor(decision.colorHex, DEFAULT_OPEN_HEX)

  local selFrom, selLen, insertText, colorStart
  if decision.alsoRaw == true then
    local rawClean = (decision.lineText:gsub('[\r\n]', ' '))
    selFrom = 0
    selLen = utf8Mod.utf16Length(rawClean)
    insertText = rawClean .. '\n' .. prefix .. cleanRep
    colorStart = selLen + 1 + utf8Mod.utf16Length(prefix)
  else
    selFrom = utf8Mod.utf16Length(prefix)
    selLen = utf8Mod.utf16Length(decision.lineText) - selFrom
    insertText = cleanRep
    colorStart = selFrom
  end
  if selLen <= 0 then return false end

  local okSel, selRes = pcall(selFn, selFrom, selLen)
  if not okSel or selRes ~= true then
    pcall(deselFn)
    return false
  end

  local okRep = pcall(repFn, insertText)
  if okRep then
    local okSel2, sel2 = pcall(selFn, colorStart, utf8Mod.utf16Length(cleanRep))
    if okSel2 and sel2 == true then pcall(fgFn, r, g, b) end
  end
  pcall(deselFn)
  return okRep == true
end

function M.printLine(text, echoFn)
  local fn = type(echoFn) == 'function' and echoFn or rawget(_G, 'echo')
  if type(fn) ~= 'function' then return false end
  local ok = pcall(fn, tostring(text) .. '\n')
  return ok == true
end

return M
