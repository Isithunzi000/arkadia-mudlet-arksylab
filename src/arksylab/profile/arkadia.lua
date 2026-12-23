-- Arkadia (PL) host profile from pinned arksylab-js data (gen_data.profile).
local genData = require("arksylab.gen_data")

local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, val in pairs(v) do out[k] = deepCopy(val) end
  return out
end

return { arkadiaProfile = deepCopy(genData.profile) }
