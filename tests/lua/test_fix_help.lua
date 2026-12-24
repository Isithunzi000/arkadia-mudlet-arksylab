-- Regression tests for help update info and auto dialect command delegation.
local cmdA = require("arksylab.adapter.commands")
local m = require("arksylab.messages")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")

return {
  { name = "pomoc lists /arksylab aktualizuj update instructions and default echo on in PL and EN", fn = function()
    for _, loc in ipairs({ "pl", "en" }) do
      local prof = { locale = loc, dialectNames = ark.dialectNames, carrierCommands = ark.carrierCommands }
      local printed = {}
      local deps = {
        profile = prof,
        outputPrint = function(line)
          assert(type(line) == "string" and not line:find("\n", 1, true))
          printed[#printed + 1] = line
        end,
      }
      cmdA.runPluginCommand("pomoc", deps)
      local joined = table.concat(printed, "\n")
      assert(joined:find("/arksylab aktualizuj", 1, true), "help must mention /arksylab aktualizuj for " .. loc)
      assert(joined:find("Mudlet", 1, true))
      local expectedExtra = m.MESSAGES[loc]["help.mudletExtra"]
      assert(type(expectedExtra) == "string", "help.mudletExtra defined in locale " .. loc)
      assert(joined:find(expectedExtra, 1, true), "help contains Mudlet extra block in " .. loc)
      local short = {}
      local depsEn = {
        profile = prof,
        outputPrint = function(line) short[#short + 1] = line end,
      }
      cmdA.runPluginCommand("help", depsEn)
      assert(table.concat(short, "\n"):find("/arksylab aktualizuj", 1, true), "help alias also lists update command")
    end
  end },

  { name = "dialect auto command delegates to onDialectAuto and never prints notices itself", fn = function()
    local printed, calls = {}, 0
    local state = {
      getDialectMode = function() return "auto" end,
      getDialectName = function() return "czlowiek" end,
    }
    local deps = {
      state = state,
      outputPrint = function(line) printed[#printed + 1] = line end,
      onDialectAuto = function()
        calls = calls + 1
        return { pending = true, dialectName = "czlowiek" }
      end,
    }
    cmdA.runPluginCommand("dialekt auto", deps)
    cmdA.runPluginCommand("dialekt", deps)
    h.eq(calls, 2, "both auto forms invoke onDialectAuto")
    h.eq(#printed, 0, "command must not print pending or dialect.auto notices")

    deps.onDialectAuto = function()
      deps.outputPrint(m.translate("dialect.set", { dialect = "elf" }, "pl"))
    end
    cmdA.runPluginCommand("dialekt auto", deps)
    h.deepEq(printed, { m.translate("dialect.set", { dialect = "elf" }, "pl") }, "controller output is not duplicated by command")
  end },
}
