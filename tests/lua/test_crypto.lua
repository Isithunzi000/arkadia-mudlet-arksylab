local c = require("arksylab.crypto")
local sha256mod = require("arksylab.sha256")
local scryptLua = require("arksylab.scrypt_lua")
local h = require("test_helpers")

return {
  { name = "sha256 empty and abc (binary digest)", fn = function()
    h.eq(h.binToHex(c.sha256("")), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    h.eq(h.binToHex(c.sha256("abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    h.deepEq(sha256mod.hashBytes("abc"), c.sha256("abc"))
  end },

  { name = "hmac-sha256 rfc4231 test case 1", fn = function()
    local key = string.rep(string.char(0x0b), 20)
    h.eq(h.binToHex(c.hmacSha256(key, "Hi There")),
      "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
  end },

  { name = "scrypt rfc7914 vectors (pure-Lua small N and native C N=1024 p=16)", fn = function()
    local v1 = scryptLua.scryptSync("", "", { N = 16, r = 1, p = 1, dkLen = 64 })
    h.eq(h.binToHex(v1),
      "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442" ..
      "fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")
    local m = h.nativeModule()
    local v2 = m.scrypt("password", "NaCl", 1024, 8, 16, 64)
    assert(v2 ~= nil, "native scrypt failed")
    h.eq(h.binToHex(v2),
      "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b373162" ..
      "2eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640")
  end },

  { name = "chacha20 rfc8439 section 2.4.2", fn = function()
    local key = h.hexToBin("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
    local nonce = h.hexToBin("000000000000004a00000000")
    local pt = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
    local expected =
      "6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0b" ..
      "f91b65c5524733ab8f593dabcd62b3571639d624e65152ab8f530c359f0861d8" ..
      "07ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab7793736" ..
      "5af90bbf74a35be6b40b8eedf2785e42874d"
    h.eq(h.binToHex(c.chacha20(key, nonce, pt, 1)), expected)
  end },

  { name = "poly1305 rfc8439 section 2.5.2", fn = function()
    local key = h.hexToBin("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b")
    h.eq(h.binToHex(c.poly1305("Cryptographic Forum Research Group", key)), "a8061dc1305136c6c22b8baf0c0127a9")
  end },

  { name = "chacha20-poly1305 rfc8439 section 2.8.2", fn = function()
    local key = h.hexToBin("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f")
    local nonce = h.hexToBin("070000004041424344454647")
    local aad = h.hexToBin("50515253c0c1c2c3c4c5c6c7")
    local pt = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
    local out = c.chacha20Poly1305Encrypt(key, nonce, pt, aad)
    local expectedCt =
      "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6" ..
      "3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3" ..
      "692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7" ..
      "bc3ff4def08e4b7a9de576d26586cec64b6116"
    local expectedTag = "1ae10b594f09e26a7e902ecbd0600691"
    h.eq(h.binToHex(out:sub(1, #out - 16)), expectedCt)
    h.eq(h.binToHex(out:sub(#out - 15)), expectedTag)
    h.eq(c.chacha20Poly1305Decrypt(key, nonce, out, aad), pt)
  end },

  { name = "aead tamper detection (bit flip in tag and in ciphertext)", fn = function()
    local key = string.rep(string.char(7), 32)
    local nonce = string.rep(string.char(3), 12)
    local pt = "arkadia payload"
    local out = c.chacha20Poly1305Encrypt(key, nonce, pt)
    local last = string.byte(out, #out)
    local bad1 = out:sub(1, #out - 1) .. string.char(h.bxor32(last, 1) % 256)
    h.eq(c.chacha20Poly1305Decrypt(key, nonce, bad1), nil)
    local first = string.byte(out, 1)
    local bad2 = string.char(h.bxor32(first, 1) % 256) .. out:sub(2)
    h.eq(c.chacha20Poly1305Decrypt(key, nonce, bad2), nil)
  end },

  { name = "aead wrong key and wrong nonce fail closed", fn = function()
    local key = string.rep(string.char(7), 32)
    local nonce = string.rep(string.char(3), 12)
    local out = c.chacha20Poly1305Encrypt(key, nonce, "x")
    h.eq(c.chacha20Poly1305Decrypt(string.rep(string.char(8), 32), nonce, out), nil)
    h.eq(c.chacha20Poly1305Decrypt(key, string.rep(string.char(4), 12), out), nil)
  end },
}
