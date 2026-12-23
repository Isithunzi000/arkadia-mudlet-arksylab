local popMod = require("arksylab.adapter.colorsPopup")
local stMod = require("arksylab.adapter.state")
local h = require("test_helpers")

local function labelCount(stub)
  local n = 0
  for _ in pairs(stub.state.geyserLabels) do n = n + 1 end
  return n
end

local function makeEnv(over)
  over = over or {}
  local store = h.makeMemStore()
  local state = stMod.createCharacterState({ store = store })
  local printed = {}
  local popup = popMod.createColorsPopup({
    state = state,
    getGeyser = over.getGeyser or function() return _G.Geyser end,
    outputPrint = function(t) printed[#printed + 1] = t end,
  })
  return popup, state, store, printed
end

local function findLabel(substr)
  for name, lbl in pairs(_G and select(2, next({}))) do end
end

local function findBySuffix(suffix)
  for name, lbl in pairs(stubLabels()) do
    if name:sub(-#suffix) == suffix then return lbl end
  end
  return nil
end

-- helper without globals: search via debug registry not needed, find through exposed labels list
local function allLabels(stub)
  local out = {}
  for _, lbl in pairs(stub.state.geyserLabels) do out[#out + 1] = lbl end
  return out
end

return {
  { name = "palette has 24 unique hex colors including both defaults and deterministic luminance contrast", fn = function(stub)
    local p = popMod.PALETTE_HEX
    h.eq(#p, 24, '24 swatches')
    local seen = {}
    local foundOpen, foundKeyed = false, false
    for _, hex in ipairs(p) do
      assert(hex:match('^#%x%x%x%x%x%x$'), 'bad hex ' .. tostring(hex))
      assert(not seen[hex], 'duplicate hex ' .. hex)
      seen[hex] = true
      if hex == '#35c4ff' then foundOpen = true end
      if hex == '#b48cff' then foundKeyed = true end
    end
    assert(foundOpen and foundKeyed, 'both default colors must be in palette')
    h.eq(popMod.contrastHex(255, 255, 255), '#14141a')
    h.eq(popMod.contrastHex(0, 0, 0), '#ffffff')
  end },

  { name = "lazy build creates labels on first open only; close hides and reopen reuses same label instances", fn = function(stub)
    local popup = makeEnv()
    assert(type(popup) == 'table', 'createColorsPopup must return table')
    h.eq(labelCount(stub), 0, 'zero labels before first open')
    h.eq(popup.isOpen(), false)
    h.eq(popup.open('open'), true)
    h.eq(popup.isOpen(), true)
    h.eq(labelCount(stub), 32, 'expected 32 widget labels built once')
    local snapshot = {}
    for n, lbl in pairs(stub.state.geyserLabels) do snapshot[n] = lbl end
    popup.close()
    h.eq(popup.isOpen(), false)
    for _, lbl in pairs(snapshot) do h.eq(lbl.visible, false, 'label hidden on close') end
    h.eq(labelCount(stub), 32, 'close keeps labels for reuse')
    h.eq(popup.open('keyed'), true)
    h.eq(labelCount(stub), 32, 'reopen must not create duplicate labels')
    for n, lbl in pairs(stub.state.geyserLabels) do
      assert(lbl == snapshot[n], 'same label instance reused: ' .. n)
      h.eq(lbl.visible, true)
    end
    popup.destroy()
  end },

  { name = "swatch click sets active scope color via state, persists hex and updates preview fgColor", fn = function(stub)
    local popup, state, store = makeEnv()
    popup.open('keyed')
    -- find keyed target button and a swatch by geometry or click callbacks: click first swatch directly via labels order
    local swatches = {}
    for name, lbl in pairs(stub.state.geyserLabels) do
      local idx = name:match('probka_(%d+)$')
      if idx then swatches[tonumber(idx)] = lbl end
    end
    h.eq(#swatches, 24, '24 swatch labels present')
    local targetHex = popMod.PALETTE_HEX[3] -- #333333 (dark gray)
    swatches[3]:click()
    h.eq(state.getColors().keyed, targetHex, 'keyed color updated by swatch click')
    h.eq(state.getColors().open, '#35c4ff', 'open color unchanged when editing keyed')
    local persisted = store:get('colors')
    assert(type(persisted) == 'table' and persisted.keyed == targetHex, 'color persisted to per-character store')
    -- preview for keyed must echo with fgColor == new color (fgColor set before echo)
    local prevKeyed
    for name, lbl in pairs(stub.state.geyserLabels) do if name:match('podglad_keyed$') then prevKeyed = lbl end end
    assert(prevKeyed ~= nil, 'preview keyed label exists')
    local lastEcho = prevKeyed.echoLog[#prevKeyed.echoLog]
    h.eq(lastEcho.color, targetHex, 'preview text rendered in new keyed color')
    h.eq(lastEcho.propFgColor, targetHex, 'fgColor property matches echo color')

    -- toggle target via UI button to open and click swatch 1
    local btnOpen
    for name, lbl in pairs(stub.state.geyserLabels) do if name:match('cel_otwarty$') then btnOpen = lbl end end
    assert(btnOpen ~= nil)
    btnOpen:click()
    swatches[1]:click()
    h.eq(state.getColors().open, popMod.PALETTE_HEX[1], 'open color updated after target toggle')
    h.eq(state.getColors().keyed, targetHex, 'keyed color unchanged after switching target')
    popup.destroy()
  end },

  { name = "two synthetic preview lines are pure ASCII and every echoed label had hex fgColor set before echo", fn = function(stub)
    local popup, state = makeEnv()
    popup.open('open')
    local prevCount = 0
    for _, lbl in pairs(stub.state.geyserLabels) do
      for _, e in ipairs(lbl.echoLog) do
        assert(type(e.color) == 'string' and e.color:match('^#%x%x%x%x%x%x$') ~= nil,
          'fgColor hex must be set before echo on ' .. lbl.name .. ' got ' .. tostring(e.color))
        assert(e.color == e.propFgColor, 'echo used the exact fgColor property')
        h.assertAsciiText(e.text, 'label text')
      end
      local isPrev = lbl.name:match('podglad_') ~= nil
      if isPrev then
        prevCount = prevCount + 1
        assert(lbl.message:find('Alabaster', 1, true) ~= nil, 'preview uses synthetic Alabaster sample')
      end
      if lbl.color then h.eq(lbl.color[4], 255, 'alpha must always be 255 (no alpha channel editing)') end
    end
    h.eq(prevCount, 2, 'two preview line labels')
    popup.destroy()
  end },

  { name = "open with invalid or missing scope keeps current scope without errors; refresh reflects external hex changes", fn = function(stub)
    local popup, state = makeEnv()
    popup.open('keyed')
    popup.open('bogus_scope')
    popup.refresh()
    state.setColor('keyed', '#123456')
    popup.refresh()
    local found = false
    for _, lbl in pairs(stub.state.geyserLabels) do
      if lbl.name:match('podglad_keyed$') and lbl.echoLog[#lbl.echoLog].color == '#123456' then found = true end
    end
    assert(found, 'refresh after external hex change updates preview color')
    popup.destroy()
  end },

  { name = "missing Geyser degrades safely: returns false and prints ASCII fallback hint without throwing", fn = function(stub)
    local popup, state, store, printed = makeEnv({ getGeyser = function() return nil end })
    h.eq(popup.open('open'), false)
    assert(#printed > 0, 'fallback ASCII message printed when Geyser missing')
    for _, line in ipairs(printed) do h.assertAsciiText(line, 'fallback message') end
    h.eq(labelCount(stub), 0)
    h.eq(popup.isOpen(), false)
    popup.close()
    popup.destroy()
  end },

  { name = "destroy deletes labels and frees Geyser names so a fresh popup instance can open cleanly", fn = function(stub)
    local popup, state = makeEnv()
    popup.open('open')
    local oldLabels = allLabels(stub)
    h.eq(#oldLabels, 32)
    popup.destroy()
    h.eq(labelCount(stub), 0, 'all labels removed from Geyser registry on destroy')
    for _, lbl in ipairs(oldLabels) do h.eq(lbl.deleted, true) end
    popup.destroy() -- idempotent
    h.eq(popup.open('open'), false, 'destroyed popup cannot reopen')
    h.eq(labelCount(stub), 0)

    -- simulate fresh module instance after package reload
    local popup2 = popMod.createColorsPopup({ state = state })
    h.eq(popup2.open('open'), true)
    h.eq(labelCount(stub), 32, 'new popup after reload builds 32 fresh labels without duplicate error')
    popup2.destroy()
    h.eq(labelCount(stub), 0)
  end },
}
