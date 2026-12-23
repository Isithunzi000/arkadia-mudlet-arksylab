-- Execute all <Script> bodies from the built package XML in PUC Lua 5.1.5 with mudlet_stub.
-- Deliberately does NOT add src/ to package.path so require() must resolve via package.preload from XML.
package.path = "tests/lua/?.lua;" .. package.path
local stub = dofile("tests/lua/mudlet_stub.lua")
stub.reset({ home = (os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"):gsub("\\", "/") .. "/arksylab_xml_boot_home" })

local xmlPath = arg[1]
local f = assert(io.open(xmlPath, "rb"))
local xml = f:read("*a")
f:close()

local function unescapeXml(s)
  s = s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&")
  return s
end

local scripts = {}
for block in xml:gmatch("<Script[^>]*>(.-)</Script>") do
  local name = block:match("<name>(.-)</name>")
  local body = block:match("<script>(.-)</script>")
  assert(name and body, "malformed Script block in XML")
  scripts[#scripts + 1] = { name = unescapeXml(name), body = unescapeXml(body) }
end
assert(#scripts > 20, "expected many module scripts plus bootstrap, got " .. #scripts)

-- clear any cached modules so require must use package.preload defined by XML
for k in pairs(package.loaded) do
  if type(k) == "string" and k:find("^arksylab%.") then package.loaded[k] = nil end
end

local function runAll()
  for i, s in ipairs(scripts) do
    local chunk, err = loadstring(s.body)
    assert(chunk ~= nil, "compile failed in script " .. tostring(s.name) .. ": " .. tostring(err))
    chunk()
  end
end

local function counts()
  local trig, aliases = 0, 0
  for _, item in pairs(stub.state.items) do
    if item.kind == "trigger" and not item.isGroup then trig = trig + 1 end
    if item.kind == "alias" then aliases = aliases + 1 end
  end
  return trig, aliases
end

runAll()
assert(type(_G.arksylab) == "table" and type(_G.arksylab.app) == "table", "plugin did not start from XML bootstrap")
local app1 = _G.arksylab.app
assert(app1.isStarted() == true and app1.isDestroyed() == false)
local t1, a1 = counts()
assert(t1 == 1 and a1 == 3, "expected 1 trigger and 3 aliases after first XML load, got " .. t1 .. " and " .. a1)
local handlers1 = stub.handlerCount()
assert(handlers1 > 0, "GMCP/system event handlers must be registered")
local preloadedCount = 0
for k in pairs(package.loaded) do if type(k) == "string" and k:find("^arksylab%.") then preloadedCount = preloadedCount + 1 end end
assert(preloadedCount > 20, "modules must load via package.preload without src/ path")
print("XML_BOOT_OK modules=" .. tostring(preloadedCount))

-- reload XML scripts a second time in the same Lua state (same global env, fresh package.loaded handled by bootstrap)
runAll()
local app2 = _G.arksylab and _G.arksylab.app
assert(type(app2) == "table" and app2 ~= app1, "reload must install a fresh app instance")
assert(app1.isDestroyed() == true, "previous app instance must be destroyed on XML reload")
assert(app2.isStarted() == true and app2.isDestroyed() == false)
local t2, a2 = counts()
assert(t2 == 1 and a2 == 3, "reload must not duplicate triggers/aliases")
assert(stub.handlerCount() == handlers1, "reload must not leak duplicate event handlers")
app2.destroy()
assert(stub.itemCount("alias") == 0 and stub.handlerCount() == 0, "teardown after XML reload cleans all items and handlers")
print("XML_RELOAD_OK")
