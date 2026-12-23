local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

local cases = {}

table.insert(cases, { name = "timers fire at delay, killTimer cancels, repeating timer stops", fn = function(stub)
  local log = {}
  local id1 = tempTimer(0.05, function() table.insert(log, "a@" .. tostring(stub.state.nowMs)) end)
  tempTimer(0.02, function() table.insert(log, "b@" .. tostring(stub.state.nowMs)) end)
  local kid = tempTimer(0.01, function() table.insert(log, "never") end)
  assert(killTimer(kid) == true)
  eq(stub.pendingTimerCount(), 2, "pending before run")
  stub.advanceMs(15)
  eq(#log, 0, "nothing before 20ms")
  stub.advanceMs(5)
  eq(log[1], "b@20", "first timer at 20ms")
  eq(stub.pendingTimerCount(), 1, "one-shot removed")
  stub.advanceMs(30)
  eq(log[2], "a@50", "second timer at 50ms")
  eq(stub.pendingTimerCount(), 0, "all consumed")
  eq(id1 ~= kid, true)

  local ticks = 0
  local rid
  rid = tempTimer(0.1, function()
    ticks = ticks + 1
    if ticks == 3 then killTimer(rid) end
  end, true)
  stub.advanceSec(0.5)
  eq(ticks, 3, "repeating ran 3 times then killed")
  eq(stub.pendingTimerCount(), 0, "repeating removed")
  eq(id1, id1)
end })

table.insert(cases, { name = "runUntilIdle drains zero-delay chains and counts live timers", fn = function(stub)
  local steps = 0
  local function again()
    steps = steps + 1
    if steps < 25 then tempTimer(0, again) end
  end
  tempTimer(0, again)
  eq(stub.pendingTimerCount(), 1)
  stub.runUntilIdle()
  eq(steps, 25)
  eq(stub.pendingTimerCount(), 0)
end })

table.insert(cases, { name = "anonymous event handlers receive (eventName, ...) and unregister by id", fn = function(stub)
  local seen = {}
  local h1 = registerAnonymousEventHandler("gmcp.Char.Info", function(ev, payload)
    table.insert(seen, "h1:" .. ev .. ":" .. payload.race)
  end)
  registerAnonymousEventHandler("gmcp.Char.Info", function(ev, payload)
    table.insert(seen, "h2:" .. tostring(payload.id))
  end)
  registerAnonymousEventHandler("other.Event", function() table.insert(seen, "other") end)
  eq(stub.handlerCount(), 3)
  stub.fireEvent("gmcp.Char.Info", { race = "elf", id = 42 })
  eq(#seen, 2)
  eq(seen[1], "h1:gmcp.Char.Info:elf")
  eq(seen[2], "h2:42")
  assert(killAnonymousEventHandler(h1) == true)
  eq(stub.handlerCount(), 2)
  stub.fireEvent("gmcp.Char.Info", { race = "human", id = 7 })
  eq(#seen, 3, "removed handler not called")
end })

table.insert(cases, { name = "perm* contracts: group true, exists number 0, parent rules", fn = function(stub)
  local g = permGroup("arksylab_triggers", "trigger")
  eq(g, true, "permGroup returns true")
  eq(type(exists("arksylab_missing", "trigger")), "number")
  eq(exists("arksylab_missing", "trigger"), 0)
  local tid = permRegexTrigger("arksylab_line", "arksylab_triggers", { "^(.-): (.+)$" }, "return true")
  assert(type(tid) == "number" and tid > 0, "permRegexTrigger returns numeric id")
  eq(exists("arksylab_line", "trigger") > 0, true)
  local badTid, errT = permRegexTrigger("bad_t", "nonexistent_group", { ".*" }, "return true")
  eq(badTid, nil, "missing parent rejected")
  assert(type(errT) == "string" and errT:find("not found", 1, true))

  local a1, err1 = permAlias("arksylab_cmd", 0, "^arksylab", "return true")
  eq(a1, nil, "parent 0 rejected like real Mudlet")
  assert(type(err1) == "string" and err1:find("parent '0' not found", 1, true))
  local a2 = permAlias("arksylab_cmd", "", "^arksylab", "return true")
  assert(type(a2) == "number" and a2 > 0)
  local item = stub.findItem("arksylab_cmd", "alias")
  eq(item.parent, "")

  -- Mudlet 5.0.1: kill* refuses permanent items; temporary items are killed by name/id.
  assert(killTrigger("arksylab_triggers") == false, "killTrigger refuses permanent group")
  eq(exists("arksylab_line", "trigger") > 0, true, "permanent trigger survives killTrigger")
  assert(killAlias("arksylab_cmd") == false, "killAlias refuses permanent alias")
  eq(exists("arksylab_cmd", "alias") > 0, true, "permanent alias survives killAlias")

  local ttid = tempRegexTrigger(".*", "return true")
  local atid = tempAlias("^as", "return true")
  assert(type(ttid) == "number" and type(atid) == "number")
  assert(killTrigger(tostring(ttid)) == true)
  eq(exists(tostring(ttid), "trigger"), 0, "temporary trigger removed")
  assert(killAlias(tostring(atid)) == true)
  eq(exists(tostring(atid), "alias"), 0, "temporary alias removed")
end })

table.insert(cases, { name = "send, sendGMCP pcall safety, echoes and home dir", fn = function(stub)
  assert(send("as ob_12 ka", false) == true)
  eq(#stub.state.sends, 1)
  eq(stub.state.sends[1].cmd, "as ob_12 ka")
  eq(stub.state.sends[1].show, false)
  eq(#stub.state.gmcpSent, 0)
  assert(pcall(sendGMCP, "char.info", nil))
  eq(#stub.state.gmcpSent, 1)

  stub.state.raiseGmcpError = true
  local ok, err = pcall(sendGMCP, "char.info")
  eq(ok, false, "pcall catches disabled GMCP error")
  assert(type(err) == "string")
  stub.state.raiseGmcpError = false

  echo("plain")
  cecho("<red>colored")
  decho("<255,0,0>de")
  eq(#stub.state.echoes, 1)
  eq(#stub.state.cechoes, 1)
  eq(#stub.state.dechoes, 1)
  eq(getMudletHomeDir(), stub.state.home)
end })

return cases
