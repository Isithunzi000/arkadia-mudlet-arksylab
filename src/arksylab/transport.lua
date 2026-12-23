-- Trigger and alias registration/teardown for ArkSylab Mudlet package.
-- Mudlet 5.0.1 contracts verified in C++ source and on real client:
-- killTrigger and killAlias only kill TEMPORARY items; perm* items belong to the
-- profile (survive uninstallPackage and get persisted into profile XML causing
-- duplicates on reload/restart). Therefore we register temporary items via
-- tempRegexTrigger(pattern, code) and tempAlias(regex, code) and kill them by
-- their numeric ids (item name is tostring(id) in C++). Matched alias suppresses
-- original command send so scripts own sending via send(cmd, false).

local M = {}

M.TRIGGER_PATTERN = '.*'
M.TRIGGER_CODE = 'if arksylab and arksylab.onLine then arksylab.onLine(line) end'

M.ALIASES = {
  {
    name = 'arksylab_alias_plugin',
    regex = '^/[Aa][Rr][Kk][Ss][Yy][Ll][Aa][Bb]($|[ \\t].*)$',
    code = 'if arksylab and arksylab.onCommandInput then arksylab.onCommandInput() end',
  },
  {
    name = 'arksylab_alias_ash',
    regex = '^[Aa][Ss][Hh]($|[ \\t].*)$',
    code = 'if arksylab and arksylab.onAsAshInput then arksylab.onAsAshInput() end',
  },
  {
    name = 'arksylab_alias_as',
    regex = '^[Aa][Ss]($|[ \\t].*)$',
    code = 'if arksylab and arksylab.onAsAshInput then arksylab.onAsAshInput() end',
  },
}

local live = { triggerId = nil, aliasIds = {} }

function M.teardown(env)
  env = env or _G
  if live.triggerId ~= nil and type(env.killTrigger) == 'function' then
    pcall(env.killTrigger, tostring(live.triggerId))
  end
  live.triggerId = nil
  if type(env.killAlias) == 'function' then
    for _, id in ipairs(live.aliasIds) do
      pcall(env.killAlias, tostring(id))
    end
  end
  live.aliasIds = {}
  return true
end

function M.init(env)
  env = env or _G
  if type(env.tempRegexTrigger) ~= 'function' or type(env.tempAlias) ~= 'function' then
    return false
  end
  M.teardown(env)
  local okT, tid = pcall(env.tempRegexTrigger, M.TRIGGER_PATTERN, M.TRIGGER_CODE)
  if not okT or type(tid) ~= 'number' then
    return false
  end
  live.triggerId = tid
  for _, a in ipairs(M.ALIASES) do
    local okA, aid = pcall(env.tempAlias, a.regex, a.code)
    if not okA or type(aid) ~= 'number' then
      M.teardown(env)
      return false
    end
    live.aliasIds[#live.aliasIds + 1] = aid
  end
  return true
end

function M.activeCounts()
  return { triggers = (live.triggerId ~= nil) and 1 or 0, aliases = #live.aliasIds }
end

return M
