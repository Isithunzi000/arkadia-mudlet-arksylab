local safedata = require("arksylab.safedata")

local function deepEq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not deepEq(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

return {
  { name = "round-trip binary strings, booleans, integers and arrays", fn = function()
    local allBytes = {}
    for i = 0, 255 do allBytes[#allBytes + 1] = string.char(i) end
    local bin = table.concat(allBytes)
    local data = {
      text = "hello world",
      bin = bin,
      pass = 'line1\n"quoted" \\ \r\nend',
      flag = true,
      off = false,
      neg = -12345,
      width = 80,
      list = { 10, 20, 30 },
      nested = { inner = { ["key with space"] = "value" } },
    }
    local s = safedata.serialize(data)
    assert(s ~= nil, s)
    local back, err = safedata.loadDataText(s)
    assert(back ~= nil, tostring(err))
    assert(deepEq(data, back), "round-trip mismatch")
    assert(#back.bin == 256)
  end },

  { name = "serialization is deterministic regardless of insertion order", fn = function()
    local a = {}
    a["z"] = 1; a["a"] = 2; a["m"] = 3
    local b = {}
    b["m"] = 3; b["a"] = 2; b["z"] = 1
    assert(safedata.serialize(a) == safedata.serialize(b), "non-deterministic order")
  end },

  { name = "serializer rejects cycles, floats, functions and metatables cleanly", fn = function()
    local cyc = {}
    cyc.self = cyc
    assert(safedata.serialize(cyc) == nil)
    assert(safedata.serialize({ x = 1.5 }) == nil)
    assert(safedata.serialize({ x = function() end }) == nil)
    assert(safedata.serialize(setmetatable({}, {})) == nil)
    assert(safedata.serialize("not a table") == nil)
  end },

  { name = "loader rejects code injection without executing side effects", fn = function(stub)
    local root = rawget(_G, "ARKSYLAB_TEST_ROOT") or "."
    local dir = root .. "/build"
    local marker1 = dir .. "/arksylab_test_pwn1_never_create.marker"
    local marker2 = dir .. "/arksylab_test_pwn2_never_create.marker"
    os.remove(marker1)
    os.remove(marker2)

    local badPayloads = {
      'return os.execute("touch ' .. marker1 .. '")',
      'return { x = (function() local f = io.open("' .. marker2 .. '","w") f:write(1) f:close() end)() }',
      'return (function() while true do end end)()',
      'return { ["a"] = 1 } os.exit(0)',
      'return { ["a"] = "unterminated }',
      'return while true do end',
      'return { x = function() return 1 end }',
      'return { ["a"] = math.random }',
    }
    for idx, src in ipairs(badPayloads) do
      local res, why = safedata.loadDataText(src)
      assert(res == nil, "accepted malicious payload #" .. idx)
      assert(type(why) == "string")
    end

    local deep = "return " .. string.rep("{", 5000) .. "}" .. string.rep("}", 5000)
    assert(safedata.loadDataText(deep) == nil, "deep nesting rejected")

    assert(io.open(marker1, "rb") == nil, "marker1 created!")
    assert(io.open(marker2, "rb") == nil, "marker2 created!")
  end },

  { name = "code-like text inside legitimate strings is preserved verbatim", fn = function()
    local tricky = 'os.exit(1); while true do end; " } return {'
    local data = { note = tricky }
    local s = safedata.serialize(data)
    local back = safedata.loadDataText(s)
    assert(back ~= nil and back.note == tricky, "string literal content altered")
  end },
}
