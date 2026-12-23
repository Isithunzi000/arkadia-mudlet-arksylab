local s = require("arksylab.syllables")
local f = require("arksylab.frame")
local idx = require("arksylab.index")
local ark = require("arksylab.profile.arkadia").arkadiaProfile
local h = require("test_helpers")
local u = require("arksylab.utf8")

return {
  { name = "every golden vector decodes: wire -> frame -> content", fn = function()
    local golden = h.readJson(h.testRoot() .. "/tests/vectors/golden.json")
    local tables = s.loadDefaultDialects()
    local key = h.deriveKeyNative(golden.passphrase)
    for _, v in ipairs(golden.vectors) do
      local tab = tables.byId[v.dialectId]
      local dec = s.syllablesToBytes(v.wire, tab)
      local label = v.dialect .. "/" .. v.mode .. "/" .. v.label
      h.eq(h.binToHex(dec.bytes), v.frameHex, "wire mismatch " .. label)
      local fr = f.decodeFrame(dec.bytes, { key = (v.mode == "keyed") and key or nil })
      assert(fr ~= nil, "frame rejected " .. label)
      h.eq(fr.dialectId, v.dialectId, label)
      h.eq(fr.mode, v.mode, label)
      h.eq(h.binToHex(fr.content), v.contentHex, "content mismatch " .. label)
    end
  end },

  { name = "golden vectors cover every dialect x mode and boundary lengths", fn = function()
    local golden = h.readJson(h.testRoot() .. "/tests/vectors/golden.json")
    for id = 0, 7 do
      for _, mode in ipairs({ "open", "keyed" }) do
        local count = 0
        local hasEmpty, hasOneByte = false, false
        for _, v in ipairs(golden.vectors) do
          if v.dialectId == id and v.mode == mode then
            count = count + 1
            if v.contentHex == "" then hasEmpty = true end
            if #v.contentHex == 2 then hasOneByte = true end
          end
        end
        assert(count >= 4, "too few vectors for " .. id .. " " .. mode)
        assert(hasEmpty, "missing empty vector")
        assert(hasOneByte, "missing one-byte vector")
      end
    end
    local labels = {}
    local wires = {}
    local wireCount = 0
    for _, v in ipairs(golden.vectors) do
      labels[v.label] = true
      if not wires[v.wire] then wires[v.wire] = true; wireCount = wireCount + 1 end
    end
    assert(labels["max-open"] and labels["max-keyed"])
    h.eq(wireCount, #golden.vectors)
  end },

  { name = "encodeFrame, wire packing and codec decode reproduce golden vectors", fn = function()
    local golden = h.readJson(h.testRoot() .. "/tests/vectors/golden.json")
    local tables = s.loadDefaultDialects()
    local key = h.deriveKeyNative(golden.passphrase)
    local codec = idx.createCodec({ tables = tables, profile = ark })
    for _, v in ipairs(golden.vectors) do
      local content = h.hexToBin(v.contentHex)
      local fr = f.encodeFrame({
        dialectId = v.dialectId, mode = v.mode, content = content, key = key,
        rng = function() return h.hexToBin(v.nonceHex) end,
      })
      h.eq(h.binToHex(fr), v.frameHex, "re-encoded frame mismatch")
      local wire = s.bytesToSyllables(fr, tables.byId[v.dialectId])
      h.eq(wire, v.wire, "re-encoded wire mismatch")
      local res = codec.decodePayload(v.wire, { key = (v.mode == "keyed") and key or nil })
      assert(res ~= nil, "codec decodePayload failed")
      h.eq(res.text, u.decodeLossy(content))
      h.eq(res.dialectId, v.dialectId)
      h.eq(res.mode, v.mode)
    end
  end },
}
