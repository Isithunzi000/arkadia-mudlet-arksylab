local f = require("arksylab.frame")
local s = require("arksylab.syllables")
local h = require("test_helpers")

return {
  { name = "crc8 known vectors (poly 0x07, init 0x00, msb-first)", fn = function()
    h.eq(f.crc8("123456789"), 0xf4)
    h.eq(f.CRC8_POLY, 0x07)
    h.eq(f.crc8(""), 0x00)
    local function refCrc(b)
      local crc = b
      for _ = 1, 8 do
        if crc >= 128 then
          crc = h.bxor32((crc - 128) * 2, 7)
        else
          crc = crc * 2
        end
      end
      return crc
    end
    for b = 0, 255 do h.eq(f.crc8(string.char(b)), refCrc(b)) end
  end },

  { name = "frame constants", fn = function()
    h.eq(f.FRAME_VERSION, 1)
    h.eq(f.MAX_WIRE_CHARS, 3736)
    h.eq(f.MAX_FRAME_BYTES, 1245)
    assert(f.maxContentBytes("open") > f.maxContentBytes("keyed"))
    h.eq(f.maxContentBytes("open"), 1241)
    h.eq(f.maxContentBytes("keyed"), 1214)
    h.assertThrows(function() f.maxContentBytes("bad") end, "unknown mode")
  end },

  { name = "open frame layout: version nibble, dialect bits, mode bit, BE length", fn = function()
    local frame = f.encodeFrame({ dialectId = 3, mode = "open", content = string.char(1, 2, 3) })
    local b0, b1, b2 = string.byte(frame, 1, 3)
    h.eq(math.floor(b0 / 16), f.FRAME_VERSION)
    h.eq(b0 % 2, 0)
    h.eq(math.floor(b0 / 2) % 8, 3)
    local bodyLen = b1 * 256 + b2
    h.eq(bodyLen, 4)
    h.eq(#frame, 3 + 4)
  end },

  { name = "keyed frame layout: nonce 12 + ciphertext + tag 16", fn = function()
    local key = h.deriveKeyNative("test-passphrase")
    local content = "secret content"
    local rng = h.rngSeq(42)
    local frame = f.encodeFrame({ dialectId = 5, mode = "keyed", content = content, key = key, rng = rng })
    local b0, b1, b2 = string.byte(frame, 1, 3)
    h.eq(b0 % 2, 1)
    h.eq(math.floor(b0 / 2) % 8, 5)
    local bodyLen = b1 * 256 + b2
    h.eq(bodyLen, 12 + #content + 16)
    h.eq(#frame, 3 + bodyLen)
  end },

  { name = "open frame round trip", fn = function()
    for dialectId = 0, 7 do
      local content = "content for " .. dialectId
      local frame = f.encodeFrame({ dialectId = dialectId, mode = "open", content = content })
      local dec = f.decodeFrame(frame, {})
      assert(dec ~= nil, "dialect " .. dialectId)
      h.eq(dec.dialectId, dialectId)
      h.eq(dec.mode, "open")
      h.eq(dec.version, f.FRAME_VERSION)
      h.eq(dec.content, content)
    end
  end },

  { name = "keyed frame round trip with derived key", fn = function()
    local key = h.deriveKeyNative("shared secret")
    local content = "keyed payload"
    local frame = f.encodeFrame({ dialectId = 2, mode = "keyed", content = content, key = key, rng = h.rngSeq(7) })
    local dec = f.decodeFrame(frame, { key = key })
    assert(dec ~= nil)
    h.eq(dec.mode, "keyed")
    h.eq(dec.content, content)
  end },

  { name = "keyed frame without a key fails closed", fn = function()
    local key = h.deriveKeyNative("shared secret")
    local frame = f.encodeFrame({ dialectId = 2, mode = "keyed", content = "x", key = key, rng = h.rngSeq(7) })
    h.eq(f.decodeFrame(frame, {}), nil)
    h.eq(f.decodeFrame(frame, { key = nil }), nil)
  end },

  { name = "tampered frames fail: crc flip, tag flip, length lie, version lie", fn = function()
    local open = f.encodeFrame({ dialectId = 0, mode = "open", content = "hello arkadia" })
    local lastB = string.byte(open, #open)
    local badCrc = open:sub(1, #open - 1) .. string.char(h.bxor32(lastB, 255) % 256)
    h.eq(f.decodeFrame(badCrc, {}), nil)

    local key = h.deriveKeyNative("k")
    local keyed = f.encodeFrame({ dialectId = 1, mode = "keyed", content = "hello arkadia", key = key, rng = h.rngSeq(3) })
    local kLast = string.byte(keyed, #keyed)
    local badTag = keyed:sub(1, #keyed - 1) .. string.char(h.bxor32(kLast, 1) % 256)
    h.eq(f.decodeFrame(badTag, { key = key }), nil)
    local b3 = string.byte(keyed, 3)
    local badLen = keyed:sub(1, 2) .. string.char((b3 + 1) % 256) .. keyed:sub(4)
    h.eq(f.decodeFrame(badLen, { key = key }), nil)
    local b0 = string.byte(keyed, 1)
    local badVer = string.char(32 + (b0 % 16)) .. keyed:sub(2)
    h.eq(f.decodeFrame(badVer, { key = key }), nil)
  end },

  { name = "truncated or overlong frames are rejected", fn = function()
    local open = f.encodeFrame({ dialectId = 0, mode = "open", content = "hello arkadia" })
    h.eq(f.decodeFrame(open:sub(1, #open - 2), {}), nil)
    h.eq(f.decodeFrame(open .. "\0", {}), nil)
    h.eq(f.decodeFrame(string.char(0x10, 0x00), {}), nil)
  end },

  { name = "empty content is legal in both modes", fn = function()
    local open = f.encodeFrame({ dialectId = 0, mode = "open", content = "" })
    local dec = f.decodeFrame(open, {})
    assert(dec ~= nil)
    h.eq(#dec.content, 0)
    local key = h.deriveKeyNative("k2")
    local keyed = f.encodeFrame({ dialectId = 0, mode = "keyed", content = "", key = key, rng = h.rngSeq(9) })
    local dec2 = f.decodeFrame(keyed, { key = key })
    assert(dec2 ~= nil)
    h.eq(#dec2.content, 0)
  end },

  { name = "wrong dialect id round trip: decode does not depend on expected dialect", fn = function()
    local frame = f.encodeFrame({ dialectId = 4, mode = "open", content = "x" })
    local dec = f.decodeFrame(frame, {})
    h.eq(dec.dialectId, 4)
  end },

  { name = "content size limits: exact max fits, max+1 refuses", fn = function()
    local openMax = f.maxContentBytes("open")
    local a = f.encodeFrame({ dialectId = 0, mode = "open", content = string.rep("\0", openMax) })
    assert(f.decodeFrame(a, {}) ~= nil)
    h.assertThrows(function() f.encodeFrame({ dialectId = 0, mode = "open", content = string.rep("\0", openMax + 1) }) end, "too large")
    local key = h.deriveKeyNative("k3")
    local keyedMax = f.maxContentBytes("keyed")
    local b = f.encodeFrame({ dialectId = 0, mode = "keyed", content = string.rep("\0", keyedMax), key = key, rng = h.rngSeq(1) })
    assert(f.decodeFrame(b, { key = key }) ~= nil)
    h.assertThrows(function() f.encodeFrame({ dialectId = 0, mode = "keyed", content = string.rep("\0", keyedMax + 1), key = key, rng = h.rngSeq(1) }) end, "too large")
  end },

  { name = "wire fit: max frame encodes within MAX_WIRE_CHARS syllable chars", fn = function()
    local t = s.loadDefaultDialects()
    local openMax = f.maxContentBytes("open")
    local frame = f.encodeFrame({ dialectId = 0, mode = "open", content = string.rep("\0", openMax) })
    local wire = s.bytesToSyllables(frame, t.byId[0])
    assert(#wire <= f.MAX_WIRE_CHARS, "wire " .. #wire)
    h.eq(#wire, 3734)
  end },
}
