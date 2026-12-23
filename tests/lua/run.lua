-- Pure Lua 5.1 test runner for arksylab-mudlet-arksylab.
-- Uses an explicit ordered list in suite.lua (no shell 'ls', works on Windows too).
-- Each test_*.lua file returns an array of { name = string, fn = function(stub) ... end }.
-- Every case gets a fresh stub state and fresh arksylab.* package.loaded entries.
local scriptDir = arg and arg[0] and arg[0]:match("^(.*)[/\\][^/\\]*$") or "tests/lua"
local rootDir = scriptDir:gsub("[/\\]tests[/\\]lua$", "")
if rootDir == scriptDir then rootDir = "." end

package.path = rootDir .. "/src/?.lua;" .. rootDir .. "/src/?/init.lua;" .. scriptDir .. "/?.lua;" .. package.path

local stub = dofile(scriptDir .. "/mudlet_stub.lua")
local suiteList = dofile(scriptDir .. "/suite.lua")
assert(type(suiteList) == "table", "suite.lua must return a table of test basenames")

local passCases, failCases = 0, 0
ARKSYLAB_TEST_ROOT = rootDir
local tmpRoot = ((os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp") .. "/arksylab_lua_tests"):gsub("\\", "/")

for _, base in ipairs(suiteList) do
  assert(type(base) == "string" and base:match("^[%w_]+$"), "invalid suite entry")
  local path = scriptDir .. "/" .. base .. ".lua"
  local chunk, loadErr = loadfile(path)
  if not chunk then
    print("FAIL  " .. base .. " (load): " .. tostring(loadErr))
    failCases = failCases + 1
  else
    local okChunk, casesOrErr = pcall(chunk)
    if not okChunk or type(casesOrErr) ~= "table" then
      print("FAIL  " .. base .. " (init): " .. tostring(casesOrErr))
      failCases = failCases + 1
    else
      local filePass = 0
      local fileCases = casesOrErr
      for idx, case in ipairs(fileCases) do
        for k in pairs(package.loaded) do
          if type(k) == "string" and k:match("^arksylab%.") and k ~= "arksylab.gen_data" then
            package.loaded[k] = nil
          end
        end
        stub.reset({ home = tmpRoot .. "/" .. base .. "_" .. idx })
        local okCase, caseErr = pcall(case.fn, stub)
        if okCase then
          passCases = passCases + 1
          filePass = filePass + 1
        else
          failCases = failCases + 1
          print(string.format("FAIL  %s :: %s -> %s", base, tostring(case.name), tostring(caseErr)))
        end
      end
      print(string.format("FILE  %s: %d/%d passed", base, filePass, #fileCases))
    end
  end
end

print(string.format("SUMMARY lua: %d passed, %d failed, skipped: 0", passCases, failCases))
os.exit(failCases > 0 and 1 or 0)
