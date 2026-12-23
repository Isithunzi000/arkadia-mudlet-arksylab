-- Trigger and alias registration/teardown for ArkSylab Mudlet package.
-- Mudlet 5.0.1 contracts verified on real client (ArkSzept M3):
-- permGroup(name, "trigger") returns true; permRegexTrigger(name, parentName, {pattern}, code);
-- permAlias(name, "" root parent, pcreRegex, code); exists returns number; alias match suppresses
-- original command send so scripts own sending via send(cmd, false).

local M = {}

M.GROUP_TRIGGER = 'arksylab'
M.TRIGGER_LINE = 'arksylab_line_all'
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

function M.teardown(env)
  env = env or _G
  if type(env.killTrigger) == 'function' then
    pcall(env.killTrigger, M.GROUP_TRIGGER)
    pcall(env.killTrigger, M.TRIGGER_LINE)
  end
  if type(env.killAlias) == 'function' then
    for _, a in ipairs(M.ALIASES) do pcall(env.killAlias, a.name) end
  end
  return true
end

function M.init(env)
  env = env or _G
  M.teardown(env)
  if type(env.permGroup) ~= 'function' or type(env.permRegexTrigger) ~= 'function'
      or type(env.permAlias) ~= 'function' then
    return false
  end
  local okG, gRes = pcall(env.permGroup, M.GROUP_TRIGGER, 'trigger')
  if not okG or gRes == nil then return false end
  local okT, tRes = pcall(env.permRegexTrigger, M.TRIGGER_LINE, M.GROUP_TRIGGER, { M.TRIGGER_PATTERN }, M.TRIGGER_CODE)
  if not okT or tRes == nil then return false end
  for _, a in ipairs(M.ALIASES) do
    local okA, aRes = pcall(env.permAlias, a.name, '', a.regex, a.code)
    if not okA or aRes == nil then return false end
  end
  return true
end

return M
