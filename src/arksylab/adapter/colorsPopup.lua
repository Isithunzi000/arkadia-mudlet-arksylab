-- Geyser color palette popup for ArkSylab: 24 swatches, 2 synthetic preview lines,
-- open/keyed edit target toggle, no alpha slider, fgColor set before every echo,
-- lazy single build and full label cleanup on destroy.

local M = {}

M.PALETTE_HEX = {
  '#000000', '#1a1a1a', '#333333', '#666666', '#999999', '#cccccc', '#e6e6e6', '#ffffff',
  '#cc0000', '#e67300', '#e6b800', '#2e8b22', '#00806b', '#0059b3', '#4030c0', '#8b1a8f',
  '#35c4ff', '#b48cff', '#4d1a1a', '#4d3319', '#1a3319', '#1a3333', '#261933', '#331a26',
}

local BG_R, BG_G, BG_B = 20, 20, 26
local CONTRAST_DARK_HEX = '#14141a'
local CONTRAST_LIGHT_HEX = '#ffffff'
local PANEL_W, PANEL_H = 300, 236
local SAMPLE_OPEN = 'Alabaster: proba koloru otwartego'
local SAMPLE_KEYED = 'Alabaster: proba koloru haslowego'

local function parseRgb(hex)
  if type(hex) ~= 'string' or not hex:match('^#%x%x%x%x%x%x$') then return 0, 0, 0 end
  return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

function M.contrastHex(r, g, b)
  local lum = (299 * r + 587 * g + 114 * b) / 1000
  if lum > 140 then return CONTRAST_DARK_HEX end
  return CONTRAST_LIGHT_HEX
end

local function contrastForHex(hex)
  local r, g, b = parseRgb(hex)
  return M.contrastHex(r, g, b)
end

function M.createColorsPopup(deps)
  deps = deps or {}
  local state = assert(deps.state, 'state required')
  local getGeyser = deps.getGeyser or function() return rawget(_G, 'Geyser') end
  local outputPrint = deps.outputPrint

  local widgets = {}
  local built = false
  local openFlag = false
  local destroyed = false
  local currentScope = 'open'
  local api = {}

  local function layout()
    local l = {
      bg = { 0, 0, PANEL_W, PANEL_H },
      tytul = { 8, 6, 250, 20 },
      x = { 272, 6, 22, 20 },
      cel_otwarty = { 8, 30, 138, 22 },
      cel_haslo = { 154, 30, 138, 22 },
      podglad_open = { 8, 168, 284, 20 },
      podglad_keyed = { 8, 188, 284, 20 },
      status = { 8, 210, 284, 20 },
    }
    for i = 1, 24 do
      local col = (i - 1) % 8
      local row = math.floor((i - 1) / 8)
      l['probka_' .. i] = { 8 + col * 36, 58 + row * 36, 32, 32 }
    end
    return l
  end

  local function refresh()
    if not built or destroyed then return end
    local c = state.getColors()

    local function setBg(w, r, g, b, a)
      w:setColor(r, g, b, a or 255)
    end

    setBg(widgets.bg, BG_R, BG_G, BG_B, 255)
    widgets.bg.fgColor = CONTRAST_LIGHT_HEX
    widgets.bg:echo('')

    widgets.tytul.fgColor = CONTRAST_LIGHT_HEX
    widgets.tytul:echo('ArkSylab - wybor kolorow')

    setBg(widgets.x, 60, 60, 70, 255)
    widgets.x.fgColor = contrastForHex('#3c3c46')
    widgets.x:echo('X')

    local function styleTarget(w, active, labelText)
      local hexBg = active and '#2d5578' or '#23232c'
      setBg(w, active and 45 or 35, active and 85 or 35, active and 120 or 44, 255)
      w.fgColor = contrastForHex(hexBg)
      w:echo(labelText)
    end
    styleTarget(widgets.cel_otwarty, currentScope == 'open', 'Otwarty')
    styleTarget(widgets.cel_haslo, currentScope == 'keyed', 'Haslowe')

    for i = 1, 24 do
      local hex = M.PALETTE_HEX[i]
      local r, g, b = parseRgb(hex)
      local w = widgets['probka_' .. i]
      setBg(w, r, g, b, 255)
      w.fgColor = M.contrastHex(r, g, b)
      w:echo('')
    end

    setBg(widgets.podglad_open, BG_R, BG_G, BG_B, 255)
    widgets.podglad_open.fgColor = c.open
    widgets.podglad_open:echo(SAMPLE_OPEN)

    setBg(widgets.podglad_keyed, BG_R, BG_G, BG_B, 255)
    widgets.podglad_keyed.fgColor = c.keyed
    widgets.podglad_keyed:echo(SAMPLE_KEYED)

    widgets.status.fgColor = CONTRAST_LIGHT_HEX
    widgets.status:echo('otwarty ' .. tostring(c.open) .. ' | haslo ' .. tostring(c.keyed))
  end

  local function build()
    local okGet, g = pcall(getGeyser)
    if not okGet or type(g) ~= 'table' or type(g.Label) ~= 'table' or type(g.Label.new) ~= 'function' then
      return false
    end
    local pos = layout()
    local prefix = 'arksylab_color_popup_'
    local okAll = pcall(function()
      local function mk(key)
        local r = pos[key]
        local w = g.Label:new({
          name = prefix .. key, x = r[1], y = r[2], width = r[3], height = r[4],
          fgColor = CONTRAST_LIGHT_HEX, message = '',
        })
        widgets[key] = w
        return w
      end

      mk('bg')
      mk('tytul')
      local wx = mk('x')
      wx:setClickCallback(function() if not destroyed then api.close() end end)
      local wOpen = mk('cel_otwarty')
      wOpen:setClickCallback(function()
        if destroyed then return end
        currentScope = 'open'
        refresh()
      end)
      local wKeyed = mk('cel_haslo')
      wKeyed:setClickCallback(function()
        if destroyed then return end
        currentScope = 'keyed'
        refresh()
      end)
      for i = 1, 24 do
        local idx = i
        local ws = mk('probka_' .. i)
        ws:setClickCallback(function()
          if destroyed then return end
          state.setColor(currentScope, M.PALETTE_HEX[idx])
          refresh()
        end)
      end
      mk('podglad_open')
      mk('podglad_keyed')
      mk('status')
    end)
    if not okAll then
      for _, w in pairs(widgets) do pcall(function() w:delete() end) end
      widgets = {}
      built = false
      return false
    end
    built = true
    return true
  end

  local function fallbackPrint()
    if type(outputPrint) ~= 'function' then return end
    local c = state.getColors()
    pcall(outputPrint, 'Brak biblioteki Geyser. Komenda: /arksylab kolory otwarte|haslowe #rrggbb (otwarty: '
      .. tostring(c.open) .. ', haslo: ' .. tostring(c.keyed) .. ').')
  end

  function api.open(scope)
    if destroyed then return false end
    if scope == 'open' or scope == 'keyed' then currentScope = scope end
    if not built and not build() then
      fallbackPrint()
      return false
    end
    refresh()
    for _, w in pairs(widgets) do pcall(function() w:show() end) end
    openFlag = true
    return true
  end

  function api.close()
    if not openFlag then return end
    openFlag = false
    for _, w in pairs(widgets) do pcall(function() w:hide() end) end
  end

  function api.isOpen()
    return openFlag
  end

  function api.refresh()
    refresh()
  end

  function api.destroy()
    if destroyed then return end
    destroyed = true
    openFlag = false
    for _, w in pairs(widgets) do
      pcall(function() w:hide() end)
      pcall(function() w:delete() end)
    end
    widgets = {}
    built = false
  end

  return api
end

return M
