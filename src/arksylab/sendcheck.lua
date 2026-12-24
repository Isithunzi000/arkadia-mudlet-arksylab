-- Send-side validation with machine-readable results (port of sendcheck.js).
-- The adapter renders messages; this module never prints and never sends.

local frameMod = require("arksylab.frame")

local M = {}

M.SEND_ERRORS = {
  UNKNOWN_CARRIER = "UNKNOWN_CARRIER",
  OVER_LIMIT = "OVER_LIMIT",
  KEYED_NEEDS_PASSPHRASE = "KEYED_NEEDS_PASSPHRASE",
  KEY_DERIVING = "KEY_DERIVING",
  RECIPIENT_NOT_FOUND = "RECIPIENT_NOT_FOUND",
}

function M.checkCarrier(profile, token)
  local t = tostring(token):lower()
  for _, c in ipairs(profile.carrierCommands) do
    if c:lower() == t then return { ok = true, carrier = c } end
  end
  return {
    ok = false,
    code = M.SEND_ERRORS.UNKNOWN_CARRIER,
    token = token,
    valid = table.concat(profile.carrierCommands, " "),
  }
end

function M.checkSend(opts)
  local carrierCheck = M.checkCarrier(opts.profile, opts.carrier)
  if not carrierCheck.ok then return carrierCheck end
  local mode = opts.mode
  if mode ~= "open" and mode ~= "keyed" then error("unknown mode: " .. tostring(mode), 2) end
  if mode == "keyed" and opts.keyDeriving == true then
    return { ok = false, code = M.SEND_ERRORS.KEY_DERIVING }
  end
  if mode == "keyed" and not opts.hasPassphrase then
    return { ok = false, code = M.SEND_ERRORS.KEYED_NEEDS_PASSPHRASE }
  end
  local text = opts.text
  assert(type(text) == "string", "text must be a string")
  local actual = #text -- Lua strings hold UTF-8 bytes, so byte length == TextEncoder length
  local max = frameMod.maxContentBytes(mode)
  if actual > max then
    return { ok = false, code = M.SEND_ERRORS.OVER_LIMIT, mode = mode, max = max, actual = actual }
  end
  return { ok = true }
end

function M.buildSendLine(opts)
  local profile = opts.profile
  local mode = opts.mode
  local prefix = profile.sendPrefixes[mode]
  if prefix == nil then error("unknown mode: " .. tostring(mode), 2) end
  local adverb = opts.adverb
  local carrier = opts.carrier
  if adverb ~= nil and adverb ~= "" then
    local supports = false
    for _, c in ipairs(profile.adverbCarriers or {}) do
      if c:lower() == tostring(carrier):lower() then supports = true break end
    end
    if not supports then error("adverb not allowed for carrier: " .. tostring(carrier), 2) end
  end
  local parts = { prefix, carrier }
  if adverb ~= nil and adverb ~= "" then parts[#parts + 1] = adverb end
  if opts.recipient ~= nil and opts.recipient ~= "" then parts[#parts + 1] = opts.recipient end
  parts[#parts + 1] = opts.wire
  return table.concat(parts, " ")
end

return M
