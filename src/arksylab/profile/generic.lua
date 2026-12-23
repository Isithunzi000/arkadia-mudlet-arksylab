-- Host-agnostic profile for other MUD hosts (English dialect names, overridable fields).
local M = {}

local function defaultTable()
  return {
    name = "generic",
    carrierCommands = { "whisper", "say", "psay", "shout", "pshout", "'", '"' },
    sendPrefixes = { open = "as", keyed = "ash" },
    markers = { open = "in ArkSylab:", keyed = "in ArkSylab (pass):" },
    raceToDialectKey = {},
    fallbackDialectKey = "human",
    dialectNames = {
      human = "human", elf = "elven", gnome = "gnomish", dwarf = "dwarven",
      halfelf = "half-elven", ogre = "ogrish", halfling = "halfling",
      mutant = "mutant",
    },
    defaultColors = { open = "#35c4ff", keyed = "#b48cff" },
    maxWireChars = 3736,
    charInfoSource = { type = "gmcp", request = "char.info" },
    locale = "en",
    adverbCarriers = { "psay", "pshout", '"' },
    command = "/arksylab",
    widthControl = nil,
  }
end

function M.createGenericProfile(overrides)
  overrides = overrides or {}
  local out = defaultTable()
  for k, v in pairs(overrides) do
    if k ~= "widthControl" then out[k] = v end
  end
  local wc = overrides.widthControl
  if wc ~= nil then
    local widthMod = require("arksylab.width")
    out.widthControl = widthMod.validateWidthControl(wc)
  else
    out.widthControl = nil
  end
  return out
end

M.genericProfile = M.createGenericProfile()

return M
