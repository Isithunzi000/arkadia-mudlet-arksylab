local u = require("arksylab.utf8")
local h = require("test_helpers")

return {
  { name = "utf8 lossy decode: valid ASCII, BMP Polish and 4-byte emoji pass through", fn = function()
    h.eq(u.decodeLossy("abc"), "abc")
    h.eq(u.decodeLossy("zolw i zaba"), "zolw i zaba")
    local pol = string.char(0xc4, 0x85, 0xc5, 0xbc) -- U+0105 U+017C
    h.eq(u.decodeLossy(pol), pol)
    local emoji = string.char(0xf0, 0x9f, 0x98, 0x80)
    h.eq(u.decodeLossy(emoji), emoji)
  end },

  { name = "utf8 lossy decode: strips one leading BOM and keeps a second BOM", fn = function()
    local bom = string.char(0xef, 0xbb, 0xbf)
    h.eq(u.decodeLossy(bom .. "A"), "A")
    h.eq(u.decodeLossy(bom .. bom .. "A"), bom .. "A")
    h.eq(u.decodeLossy(bom), "")
    h.eq(u.decodeLossy(bom:sub(1, 2)), string.char(0xef, 0xbf, 0xbd))
  end },

  { name = "utf8 lossy decode: WHATWG maximal subparts for overlongs, surrogates and truncations", fn = function()
    local fffd = string.char(0xef, 0xbf, 0xbd)
    h.eq(u.decodeLossy(string.char(0xc0, 0x80)), fffd .. fffd)
    h.eq(u.decodeLossy(string.char(0xe0, 0x80, 0x80)), fffd .. fffd .. fffd)
    h.eq(u.decodeLossy(string.char(0xed, 0xa0, 0x80)), fffd .. fffd .. fffd)
    h.eq(u.decodeLossy(string.char(0xe2, 0x82)), fffd) -- truncated 3-byte sequence: one replacement
    h.eq(u.decodeLossy(string.char(0xf0, 0x9f, 0x98)), fffd)
    h.eq(u.decodeLossy(string.char(0xf4, 0x90, 0x80, 0x80)), fffd .. fffd .. fffd .. fffd)
    h.eq(u.decodeLossy(string.char(0x80)), fffd)
    h.eq(u.decodeLossy(""), "")
  end },

  { name = "utf8 utf16Length counts UTF-16 code units", fn = function()
    h.eq(u.utf16Length("abc"), 3)
    h.eq(u.utf16Length(string.char(0xc4, 0x85)), 1) -- BMP non-ASCII is 1 UTF-16 unit
    h.eq(u.utf16Length(string.char(0xf0, 0x9f, 0x98, 0x80)), 2) -- surrogate pair = 2 units
  end },
}
