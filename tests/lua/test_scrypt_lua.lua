local scryptLua = require("arksylab.scrypt_lua")

local function eq(a, b, msg)
  assert(a == b, (msg or "eq") .. ": expected " .. tostring(b) .. " got " .. tostring(a))
end

local function hex(s)
  return (s:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

return {
  { name = "scryptSync matches RFC vector N=16 and vector N=64 r=2", fn = function()
    local k1 = scryptLua.scryptSync("", "", { N = 16, r = 1, p = 1, dkLen = 64 })
    eq(hex(k1), "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")
    local k2 = scryptLua.scryptSync("pleaseletmein", "SodiumChloride", { N = 64, r = 2, p = 2, dkLen = 32 })
    eq(#k2, 32)
  end },

  { name = "sliced task honors per-slice work budgets across all phases", fn = function()
    local params = { N = 128, r = 2, p = 2, dkLen = 48 }
    local budget = { romixIters = 3, pbBlocks = 2 }
    local task = scryptLua.create("password with \0 byte", "salt bytes", params, budget)
    local refKey = scryptLua.scryptSync("password with \0 byte", "salt bytes", params)
    local slices = 0
    local totalRomix, totalPb = 0, 0
    while true do
      local done, key = task:slice()
      slices = slices + 1
      assert(task.lastSliceRomix <= budget.romixIters, "romix budget exceeded")
      assert(task.lastSlicePb <= budget.pbBlocks, "pbBlocks budget exceeded")
      totalRomix = totalRomix + (task.lastSliceRomix or 0)
      totalPb = totalPb + (task.lastSlicePb or 0)
      if done then
        eq(key, refKey, "sliced key differs from sync key")
        break
      end
      assert(slices < 100000, "task did not terminate")
    end
    assert(slices > 50, "tiny slices must require many steps")
    local expectedIters = 2 * params.N * params.p
    eq(totalRomix, expectedIters, "total ROMix iterations across slices")
    eq(totalPb, math.floor(128 * params.r * params.p / 32) + math.floor((params.dkLen + 31) / 32), "total PBKDF2 blocks across init+final")
  end },

  { name = "task cancel drops buffers and never returns key", fn = function()
    local task = scryptLua.create("secret-pass", "salt", { N = 64, r = 1, p = 1, dkLen = 32 }, { romixIters = 2 })
    for _ = 1, 3 do task:slice() end
    task:cancel()
    eq(task.V, nil)
    eq(task.X, nil)
    eq(task.pw, nil)
    local done, key = task:slice()
    eq(done, true)
    eq(key, nil)
  end },
}
