-- /arksylab subcommand vocabulary, GMCP request bytes and argument parsers.
-- Port of arksylab-js commands.js for Lua 5.1 (both locales always accepted).

local M = {}

M.COMMAND_NAMES = {
  en = {
    pass = "pass",
    passReset = "reset",
    dialect = "dialect",
    colors = "colors",
    colorsOpen = "open",
    colorsKeyed = "keyed",
    colorsReset = "reset",
    width = "width",
    echo = "echo",
    status = "status",
    help = "help",
  },
  pl = {
    pass = "haslo",
    passReset = "reset",
    dialect = "dialekt",
    colors = "kolory",
    colorsOpen = "otwarte",
    colorsKeyed = "haslowe",
    colorsReset = "reset",
    width = "szerokosc",
    echo = "echo",
    status = "status",
    help = "pomoc",
  },
}

function M.commandName(key, locale)
  local tbl = (locale == "pl") and M.COMMAND_NAMES.pl or M.COMMAND_NAMES.en
  local name = tbl[key]
  if name == nil then error("unknown command key: " .. tostring(key), 2) end
  return name
end

function M.matchCommand(key, token)
  local t = tostring(token):lower()
  return M.COMMAND_NAMES.en[key] == t or M.COMMAND_NAMES.pl[key] == t
end

function M.buildGmcpRequest(packageName)
  if type(packageName) ~= "string" or packageName:find("%S") == nil then
    error("empty gmcp package name", 2)
  end
  return string.char(255, 250, 201) .. packageName .. string.char(255, 240)
end

local function toArgs(tokens)
  local args = {}
  for i = 1, #tokens do args[i] = tostring(tokens[i]) end
  return args
end

local function isHexColor(s)
  return type(s) == "string" and #s == 7 and s:sub(1, 1) == "#" and s:sub(2):match("^%x%x%x%x%x%x$") ~= nil
end

function M.parseColorsArgs(tokens)
  local args = toArgs(tokens)
  if #args == 0 then return { action = "list" } end
  local scopeToken, hexArg = args[1], args[2]
  if M.matchCommand("colorsReset", scopeToken) then return { action = "reset" } end
  local scope = nil
  if M.matchCommand("colorsOpen", scopeToken) then scope = "open" end
  if M.matchCommand("colorsKeyed", scopeToken) then scope = "keyed" end
  if scope == nil then
    return { action = "error", code = "UNKNOWN_COLOR_SCOPE", token = scopeToken }
  end
  if hexArg == nil then return { action = "picker", scope = scope } end
  if not isHexColor(hexArg) then
    return { action = "error", code = "BAD_COLOR_HEX", color = hexArg }
  end
  return { action = "set", scope = scope, hex = hexArg:lower() }
end

function M.parseWidthArgs(tokens)
  local args = toArgs(tokens)
  if #args == 0 then return { action = "status" } end
  local head = args[1]:lower()
  if #args == 1 and head == "auto" then return { action = "auto" } end
  if #args == 1 and head == "reset" then return { action = "reset" } end
  return { action = "error", code = "UNKNOWN_WIDTH_ARG", token = table.concat(args, " ") }
end

function M.parseEchoArgs(tokens)
  local args = toArgs(tokens)
  if #args == 0 then return { action = "status" } end
  local head = args[1]:lower()
  if #args == 1 and head == "on" then return { action = "set", enabled = true } end
  if #args == 1 and head == "off" then return { action = "set", enabled = false } end
  return { action = "error", code = "UNKNOWN_ECHO_ARG", token = table.concat(args, " ") }
end

return M
