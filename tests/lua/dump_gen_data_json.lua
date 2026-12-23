-- Test helper: prints canonical JSON of require("arksylab.gen_data") for JS parity check.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local g = require("arksylab.gen_data")
local json = dofile("tests/lua/json_helper.lua")
local model = {
  libraryVersion = g.libraryVersion,
  paddingValue = g.paddingValue,
  dialects = g.dialects,
  union = g.union,
  profile = g.profile,
  kdf = g.kdf,
  frame = g.frame,
}
io.write(json.encode(model), "\n")
