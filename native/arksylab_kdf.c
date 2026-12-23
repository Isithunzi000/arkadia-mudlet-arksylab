/*
 * arksylab_kdf.c - self-contained Lua 5.1 native helper for ArkSylab (Mudlet).
 *
 * Lua functions:
 *   scrypt(password, salt, n, r, p, dklen) -> string | nil, err   (RFC 7914)
 *   random_bytes(n)                         -> string | nil, err (OS CSPRNG)
 *   atomic_write(path, content)             -> true | nil, err
 *   mkdir(path)                             -> true | nil, err
 *
 * Zero OpenSSL dependency. Lua C API symbols are resolved from the host process:
 *  - Windows: resolved dynamically from loaded modules at luaopen time (works
 *    whether Lua is statically linked in the executable or inside a Lua DLL).
 *  - Linux/macOS: resolved by the dynamic linker from executable exports.
 */

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <io.h>
#include <direct.h>
#include <fcntl.h>
#else
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#if defined(__linux__)
#include <sys/random.h>
#endif
#endif

#include <lua.h>
#include <lauxlib.h>

#if defined(_WIN32)
#define ARK_EXPORT __declspec(dllexport)
#else
#define ARK_EXPORT __attribute__((visibility("default")))
#endif

#ifdef _WIN32
typedef int (*fn_lua_gettop_t)(lua_State *);
typedef void (*fn_lua_settop_t)(lua_State *, int);
typedef void (*fn_lua_createtable_t)(lua_State *, int, int);
typedef void (*fn_lua_pushcclosure_t)(lua_State *, lua_CFunction, int);
typedef void (*fn_lua_setfield_t)(lua_State *, int, const char *);
typedef const char *(*fn_lua_pushlstring_t)(lua_State *, const char *, size_t);
typedef void (*fn_lua_pushnil_t)(lua_State *);
typedef void (*fn_lua_pushboolean_t)(lua_State *, int);
typedef const char *(*fn_luaL_checklstring_t)(lua_State *, int, size_t *);
typedef lua_Integer (*fn_luaL_checkinteger_t)(lua_State *, int);

static fn_lua_gettop_t p_lua_gettop;
static fn_lua_settop_t p_lua_settop;
static fn_lua_createtable_t p_lua_createtable;
static fn_lua_pushcclosure_t p_lua_pushcclosure;
static fn_lua_setfield_t p_lua_setfield;
static fn_lua_pushlstring_t p_lua_pushlstring;
static fn_lua_pushnil_t p_lua_pushnil;
static fn_lua_pushboolean_t p_lua_pushboolean;
static fn_luaL_checklstring_t p_luaL_checklstring;
static fn_luaL_checkinteger_t p_luaL_checkinteger;

#define lua_gettop p_lua_gettop
#define lua_settop p_lua_settop
#define lua_createtable p_lua_createtable
#define lua_pushcclosure p_lua_pushcclosure
#define lua_setfield p_lua_setfield
#define lua_pushlstring p_lua_pushlstring
#define lua_pushnil p_lua_pushnil
#define lua_pushboolean p_lua_pushboolean
#define luaL_checklstring p_luaL_checklstring
#define luaL_checkinteger p_luaL_checkinteger

static int resolve_lua_api(void) {
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, GetCurrentProcessId());
  MODULEENTRY32 me;
  HMODULE found_mod = NULL;
  if (snap == INVALID_HANDLE_VALUE) return 0;
  me.dwSize = sizeof(me);
  if (Module32First(snap, &me)) {
    do {
      FARPROC p = GetProcAddress(me.hModule, "lua_gettop");
      if (p != NULL) { found_mod = me.hModule; break; }
    } while (Module32Next(snap, &me));
  }
  CloseHandle(snap);
  if (!found_mod) return 0;
  p_lua_gettop = (fn_lua_gettop_t)GetProcAddress(found_mod, "lua_gettop");
  p_lua_settop = (fn_lua_settop_t)GetProcAddress(found_mod, "lua_settop");
  p_lua_createtable = (fn_lua_createtable_t)GetProcAddress(found_mod, "lua_createtable");
  p_lua_pushcclosure = (fn_lua_pushcclosure_t)GetProcAddress(found_mod, "lua_pushcclosure");
  p_lua_setfield = (fn_lua_setfield_t)GetProcAddress(found_mod, "lua_setfield");
  p_lua_pushlstring = (fn_lua_pushlstring_t)GetProcAddress(found_mod, "lua_pushlstring");
  p_lua_pushnil = (fn_lua_pushnil_t)GetProcAddress(found_mod, "lua_pushnil");
  p_lua_pushboolean = (fn_lua_pushboolean_t)GetProcAddress(found_mod, "lua_pushboolean");
  p_luaL_checklstring = (fn_luaL_checklstring_t)GetProcAddress(found_mod, "luaL_checklstring");
  p_luaL_checkinteger = (fn_luaL_checkinteger_t)GetProcAddress(found_mod, "luaL_checkinteger");
  return p_lua_gettop && p_lua_settop && p_lua_createtable && p_lua_pushcclosure &&
         p_lua_setfield && p_lua_pushlstring && p_lua_pushnil && p_lua_pushboolean &&
         p_luaL_checklstring && p_luaL_checkinteger;
}
#endif

static int push_nil_err(lua_State *L, const char *msg) {
  lua_pushnil(L);
  lua_pushlstring(L, msg, strlen(msg));
  return 2;
}

/* ---------------- SHA-256 (FIPS 180-4) ---------------- */

typedef struct {
  uint32_t state[8];
  uint64_t bitlen;
  unsigned char data[64];
  size_t datalen;
} sha256_ctx;

static const uint32_t SHA256_K[64] = {
  0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
  0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
  0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
  0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
  0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
  0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
  0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
  0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

#define ROTR32(a, b) (((a) >> (b)) | ((a) << (32u - (b))))
#define ROTL32(a, b) (((a) << (b)) | ((a) >> (32u - (b))))

static void sha256_transform(sha256_ctx *ctx, const unsigned char *data) {
  uint32_t m[64], a, b, c, d, e, f, g, h, i;
  for (i = 0; i < 16; i++) {
    m[i] = ((uint32_t)data[i * 4] << 24) | ((uint32_t)data[i * 4 + 1] << 16) |
           ((uint32_t)data[i * 4 + 2] << 8) | (uint32_t)data[i * 4 + 3];
  }
  for (i = 16; i < 64; i++) {
    uint32_t s0 = ROTR32(m[i - 15], 7) ^ ROTR32(m[i - 15], 18) ^ (m[i - 15] >> 3);
    uint32_t s1 = ROTR32(m[i - 2], 17) ^ ROTR32(m[i - 2], 19) ^ (m[i - 2] >> 10);
    m[i] = m[i - 16] + s0 + m[i - 7] + s1;
  }
  a = ctx->state[0]; b = ctx->state[1]; c = ctx->state[2]; d = ctx->state[3];
  e = ctx->state[4]; f = ctx->state[5]; g = ctx->state[6]; h = ctx->state[7];
  for (i = 0; i < 64; i++) {
    uint32_t s1 = ROTR32(e, 6) ^ ROTR32(e, 11) ^ ROTR32(e, 25);
    uint32_t ch = (e & f) ^ (~e & g);
    uint32_t t1 = h + s1 + ch + SHA256_K[i] + m[i];
    uint32_t s0 = ROTR32(a, 2) ^ ROTR32(a, 13) ^ ROTR32(a, 22);
    uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
    uint32_t t2 = s0 + maj;
    h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
  }
  ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
  ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

static void sha256_init(sha256_ctx *ctx) {
  ctx->datalen = 0;
  ctx->bitlen = 0;
  ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
  ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
  ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
  ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
}

static void sha256_update(sha256_ctx *ctx, const unsigned char *data, size_t len) {
  size_t i;
  for (i = 0; i < len; i++) {
    ctx->data[ctx->datalen++] = data[i];
    if (ctx->datalen == 64) {
      sha256_transform(ctx, ctx->data);
      ctx->bitlen += 512u;
      ctx->datalen = 0;
    }
  }
}

static void sha256_final(sha256_ctx *ctx, unsigned char *hash) {
  size_t i = ctx->datalen;
  ctx->data[i++] = 0x80;
  if (i > 56) {
    while (i < 64) ctx->data[i++] = 0x00;
    sha256_transform(ctx, ctx->data);
    i = 0;
  }
  while (i < 56) ctx->data[i++] = 0x00;
  ctx->bitlen += (uint64_t)ctx->datalen * 8u;
  ctx->data[56] = (unsigned char)(ctx->bitlen >> 56);
  ctx->data[57] = (unsigned char)(ctx->bitlen >> 48);
  ctx->data[58] = (unsigned char)(ctx->bitlen >> 40);
  ctx->data[59] = (unsigned char)(ctx->bitlen >> 32);
  ctx->data[60] = (unsigned char)(ctx->bitlen >> 24);
  ctx->data[61] = (unsigned char)(ctx->bitlen >> 16);
  ctx->data[62] = (unsigned char)(ctx->bitlen >> 8);
  ctx->data[63] = (unsigned char)(ctx->bitlen);
  sha256_transform(ctx, ctx->data);
  for (i = 0; i < 8; i++) {
    hash[i * 4] = (unsigned char)(ctx->state[i] >> 24);
    hash[i * 4 + 1] = (unsigned char)(ctx->state[i] >> 16);
    hash[i * 4 + 2] = (unsigned char)(ctx->state[i] >> 8);
    hash[i * 4 + 3] = (unsigned char)(ctx->state[i]);
  }
}

static void sha256_digest(const unsigned char *data, size_t len, unsigned char *out32) {
  sha256_ctx ctx;
  sha256_init(&ctx);
  sha256_update(&ctx, data, len);
  sha256_final(&ctx, out32);
}

/* ---------------- HMAC-SHA256 and PBKDF2 ---------------- */

static void hmac_sha256_prepare(const unsigned char *key, size_t keylen,
                                unsigned char *ipad, unsigned char *opad) {
  unsigned char keyhash[32];
  size_t i;
  memset(ipad, 0x36, 64);
  memset(opad, 0x5c, 64);
  if (keylen > 64) {
    sha256_digest(key, keylen, keyhash);
    for (i = 0; i < 32; i++) { ipad[i] ^= keyhash[i]; opad[i] ^= keyhash[i]; }
    memset(keyhash, 0, sizeof(keyhash));
  } else {
    for (i = 0; i < keylen; i++) { ipad[i] ^= key[i]; opad[i] ^= key[i]; }
  }
}

static void hmac_sha256_inner(const unsigned char *ipad, const unsigned char *opad,
                              const unsigned char *msg, size_t msglen, unsigned char *out32) {
  sha256_ctx ctx;
  unsigned char inner[32];
  sha256_init(&ctx);
  sha256_update(&ctx, ipad, 64);
  sha256_update(&ctx, msg, msglen);
  sha256_final(&ctx, inner);
  sha256_init(&ctx);
  sha256_update(&ctx, opad, 64);
  sha256_update(&ctx, inner, 32);
  sha256_final(&ctx, out32);
}

static int pbkdf2_hmac_sha256(const unsigned char *pass, size_t passlen,
                              const unsigned char *salt, size_t saltlen,
                              unsigned long long iter, unsigned char *out, size_t dklen) {
  unsigned char ipad[64], opad[64];
  unsigned char *blockbuf;
  unsigned char u[32], t[32];
  size_t blocks = (dklen + 31) / 32;
  size_t b, off = 0, k;
  unsigned long long it;
  int ok = 1;

  if (saltlen > (size_t)-1 - 4) return 0;
  blockbuf = (unsigned char *)malloc(saltlen + 4);
  if (!blockbuf) return 0;

  hmac_sha256_prepare(pass, passlen, ipad, opad);
  memcpy(blockbuf, salt, saltlen);
  for (b = 1; b <= blocks && ok; b++) {
    size_t chunk = dklen - off < 32 ? dklen - off : 32;
    blockbuf[saltlen] = (unsigned char)(b >> 24);
    blockbuf[saltlen + 1] = (unsigned char)(b >> 16);
    blockbuf[saltlen + 2] = (unsigned char)(b >> 8);
    blockbuf[saltlen + 3] = (unsigned char)(b);
    hmac_sha256_inner(ipad, opad, blockbuf, saltlen + 4, u);
    memcpy(t, u, 32);
    for (it = 1; it < iter; it++) {
      hmac_sha256_inner(ipad, opad, u, 32, u);
      for (k = 0; k < 32; k++) t[k] ^= u[k];
    }
    memcpy(out + off, t, chunk);
    off += chunk;
  }
  memset(blockbuf, 0, saltlen + 4);
  memset(u, 0, 32);
  memset(t, 0, 32);
  memset(ipad, 0, 64);
  memset(opad, 0, 64);
  free(blockbuf);
  return ok;
}

/* ---------------- Salsa20/8 core, BlockMix, ROMix, scrypt ---------------- */

static uint32_t load_le32(const unsigned char *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void store_le32(unsigned char *p, uint32_t v) {
  p[0] = (unsigned char)(v);
  p[1] = (unsigned char)(v >> 8);
  p[2] = (unsigned char)(v >> 16);
  p[3] = (unsigned char)(v >> 24);
}

static void salsa20_8(unsigned char block[64]) {
  uint32_t x[16], orig[16];
  int i;
  for (i = 0; i < 16; i++) { orig[i] = load_le32(block + i * 4); x[i] = orig[i]; }
  for (i = 0; i < 8; i += 2) {
    x[4] ^= ROTL32(x[0] + x[12], 7);   x[8] ^= ROTL32(x[4] + x[0], 9);
    x[12] ^= ROTL32(x[8] + x[4], 13);  x[0] ^= ROTL32(x[12] + x[8], 18);
    x[9] ^= ROTL32(x[5] + x[1], 7);    x[13] ^= ROTL32(x[9] + x[5], 9);
    x[1] ^= ROTL32(x[13] + x[9], 13);  x[5] ^= ROTL32(x[1] + x[13], 18);
    x[14] ^= ROTL32(x[10] + x[6], 7);  x[2] ^= ROTL32(x[14] + x[10], 9);
    x[6] ^= ROTL32(x[2] + x[14], 13);  x[10] ^= ROTL32(x[6] + x[2], 18);
    x[3] ^= ROTL32(x[15] + x[11], 7);  x[7] ^= ROTL32(x[3] + x[15], 9);
    x[11] ^= ROTL32(x[7] + x[3], 13);  x[15] ^= ROTL32(x[11] + x[7], 18);

    x[1] ^= ROTL32(x[0] + x[3], 7);    x[2] ^= ROTL32(x[1] + x[0], 9);
    x[3] ^= ROTL32(x[2] + x[1], 13);   x[0] ^= ROTL32(x[3] + x[2], 18);
    x[6] ^= ROTL32(x[5] + x[4], 7);    x[7] ^= ROTL32(x[6] + x[5], 9);
    x[4] ^= ROTL32(x[7] + x[6], 13);   x[5] ^= ROTL32(x[4] + x[7], 18);
    x[11] ^= ROTL32(x[10] + x[9], 7);  x[8] ^= ROTL32(x[11] + x[10], 9);
    x[9] ^= ROTL32(x[8] + x[11], 13);  x[10] ^= ROTL32(x[9] + x[8], 18);
    x[12] ^= ROTL32(x[15] + x[14], 7); x[13] ^= ROTL32(x[12] + x[15], 9);
    x[14] ^= ROTL32(x[13] + x[12], 13); x[15] ^= ROTL32(x[14] + x[13], 18);
  }
  for (i = 0; i < 16; i++) store_le32(block + i * 4, x[i] + orig[i]);
}

/* Computes BlockMix(B) directly into out (non-overlapping with B, size 128*r). */
static void blockmix_into(const uint8_t *B, uint8_t *out, size_t r) {
  unsigned char X[64];
  size_t i, j;
  memcpy(X, B + (2 * r - 1) * 64, 64);
  for (i = 0; i < 2 * r; i++) {
    size_t destBlock = (i % 2 == 0) ? (i / 2) : (r + i / 2);
    for (j = 0; j < 64; j++) X[j] ^= B[i * 64 + j];
    salsa20_8(X);
    memcpy(out + destBlock * 64, X, 64);
  }
  memset(X, 0, sizeof(X));
}

static uint64_t integerify_le64(const uint8_t *B, size_t r) {
  const unsigned char *p = B + (2 * r - 1) * 64;
  uint64_t v = 0;
  int k;
  for (k = 0; k < 8; k++) v |= ((uint64_t)p[k]) << (8 * k);
  return v;
}

static void romix(uint8_t *B, uint8_t *V, uint8_t *T, size_t r, uint32_t N) {
  size_t rbytes = 128 * r;
  uint8_t *src = B;
  uint8_t *dst = T;
  uint8_t *tmp;
  uint32_t i;
  size_t k;
  for (i = 0; i < N; i++) {
    memcpy(V + (size_t)i * rbytes, src, rbytes);
    blockmix_into(src, dst, r);
    tmp = src; src = dst; dst = tmp;
  }
  for (i = 0; i < N; i++) {
    size_t j = (size_t)(integerify_le64(src, r) % (uint64_t)N);
    const uint8_t *vrow = V + j * rbytes;
    for (k = 0; k < rbytes; k++) src[k] ^= vrow[k];
    blockmix_into(src, dst, r);
    tmp = src; src = dst; dst = tmp;
  }
  if (src != B) memcpy(B, src, rbytes);
}

static void secure_wipe(uint8_t *p, size_t n) {
  volatile uint8_t *v = (volatile uint8_t *)p;
  while (n--) *v++ = 0;
}

static int run_scrypt(const uint8_t *pass, size_t passlen,
                      const uint8_t *salt, size_t saltlen,
                      uint32_t N, uint32_t r, uint32_t p,
                      uint8_t *dk, size_t dklen) {
  size_t rbytes, bsize, vsize;
  uint8_t *B = NULL, *V = NULL, *T = NULL;
  uint32_t i;
  int ok = 0;

  if (r == 0 || p == 0 || N < 2 || (N & (N - 1)) != 0) return 0;
  if ((uint64_t)128 * r * N > (uint64_t)536870912ULL) return 0; /* 512 MiB V cap */
  if ((uint64_t)128 * r * p > (uint64_t)67108864ULL) return 0;  /* 64 MiB B cap */
  if (dklen == 0 || dklen > 4096) return 0;

  rbytes = (size_t)(128u * r);
  bsize = (size_t)rbytes * p;
  vsize = rbytes * N;
  B = (uint8_t *)malloc(bsize);
  V = (uint8_t *)malloc(vsize);
  T = (uint8_t *)malloc(rbytes);
  if (!B || !V || !T) goto done;

  if (!pbkdf2_hmac_sha256(pass, passlen, salt, saltlen, 1, B, bsize)) goto done;
  for (i = 0; i < p; i++) {
    romix(B + (size_t)i * rbytes, V, T, r, N);
  }
  if (!pbkdf2_hmac_sha256(pass, passlen, B, bsize, 1, dk, dklen)) goto done;
  ok = 1;

done:
  if (B) { secure_wipe(B, bsize); free(B); }
  if (V) { secure_wipe(V, vsize); free(V); }
  if (T) { secure_wipe(T, rbytes); free(T); }
  return ok;
}

/* ---------------- CSPRNG ---------------- */

static int os_random_fill(uint8_t *buf, size_t n) {
#if defined(_WIN32)
  typedef LONG (WINAPI *bcrypt_gen_t)(void *, unsigned char *, unsigned long, unsigned long);
  HMODULE h = LoadLibraryA("bcrypt.dll");
  bcrypt_gen_t fn;
  unsigned long status;
  if (!h) return 0;
  fn = (bcrypt_gen_t)GetProcAddress(h, "BCryptGenRandom");
  if (!fn) { FreeLibrary(h); return 0; }
  status = fn(NULL, buf, (unsigned long)n, 0x00000002UL /* BCRYPT_USE_SYSTEM_PREFERRED_RNG */);
  FreeLibrary(h);
  return status == 0 ? 1 : 0;
#elif defined(__APPLE__)
  arc4random_buf(buf, n);
  return 1;
#else
  size_t off = 0;
#if defined(__linux__)
  while (off < n) {
    ssize_t got = getrandom(buf + off, n - off, 0);
    if (got > 0) { off += (size_t)got; continue; }
    if (got < 0 && errno == EINTR) continue;
    break;
  }
  if (off == n) return 1;
#endif
  {
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return 0;
    while (off < n) {
      ssize_t got = read(fd, buf + off, n - off);
      if (got > 0) { off += (size_t)got; continue; }
      if (got < 0 && errno == EINTR) continue;
      close(fd);
      return 0;
    }
    close(fd);
    return 1;
  }
#endif
}

/* ---------------- Path helpers ---------------- */

static int contains_nul(const char *s, size_t len) {
  return memchr(s, '\0', len) != NULL;
}

#ifdef _WIN32
static wchar_t *u8_to_wide(const char *s) {
  int needed = MultiByteToWideChar(CP_UTF8, 0, s, -1, NULL, 0);
  wchar_t *out;
  if (needed <= 0) {
    int len = MultiByteToWideChar(CP_ACP, 0, s, -1, NULL, 0);
    if (len <= 0) return NULL;
    out = (wchar_t *)calloc((size_t)len, sizeof(wchar_t));
    if (out) MultiByteToWideChar(CP_ACP, 0, s, -1, out, len);
    return out;
  }
  out = (wchar_t *)calloc((size_t)needed, sizeof(wchar_t));
  if (out) {
    int i;
    MultiByteToWideChar(CP_UTF8, 0, s, -1, out, needed);
    for (i = 0; out[i] != L'\0'; i++) {
      if (out[i] == L'/') out[i] = L'\\';
    }
  }
  return out;
}
#endif

/* ---------------- Lua bindings ---------------- */

static int l_scrypt(lua_State *L) {
  size_t passlen, saltlen, dklen;
  const char *pass, *salt;
  lua_Integer n, r, p, dk;
  uint8_t dkbuf[4096];
  int ok;

  pass = luaL_checklstring(L, 1, &passlen);
  salt = luaL_checklstring(L, 2, &saltlen);
  n = luaL_checkinteger(L, 3);
  r = luaL_checkinteger(L, 4);
  p = luaL_checkinteger(L, 5);
  dk = luaL_checkinteger(L, 6);
  if (n < 2 || n > 2147483647LL || (n & (n - 1)) != 0 ||
      r < 1 || r > 1024 || p < 1 || p > 1024 || dk < 1 || dk > 4096) {
    return push_nil_err(L, "invalid scrypt parameters");
  }
  dklen = (size_t)dk;
  ok = run_scrypt((const uint8_t *)pass, passlen, (const uint8_t *)salt, saltlen,
                  (uint32_t)n, (uint32_t)r, (uint32_t)p, dkbuf, dklen);
  if (!ok) {
    secure_wipe(dkbuf, sizeof(dkbuf));
    return push_nil_err(L, "scrypt failed (memory limit or parameters)");
  }
  lua_pushlstring(L, (const char *)dkbuf, dklen);
  secure_wipe(dkbuf, sizeof(dkbuf));
  return 1;
}

static int l_random_bytes(lua_State *L) {
  lua_Integer n = luaL_checkinteger(L, 1);
  uint8_t *buf;
  if (n < 0 || n > 1048576) return push_nil_err(L, "invalid random byte count");
  if (n == 0) { lua_pushlstring(L, "", 0); return 1; }
  buf = (uint8_t *)malloc((size_t)n);
  if (!buf) return push_nil_err(L, "out of memory");
  if (!os_random_fill(buf, (size_t)n)) {
    secure_wipe(buf, (size_t)n);
    free(buf);
    return push_nil_err(L, "system csprng unavailable");
  }
  lua_pushlstring(L, (const char *)buf, (size_t)n);
  secure_wipe(buf, (size_t)n);
  free(buf);
  return 1;
}

static int l_atomic_write(lua_State *L) {
  size_t pathlen, clen, off = 0;
  const char *path = luaL_checklstring(L, 1, &pathlen);
  const char *content = luaL_checklstring(L, 2, &clen);
  char *tmpPath;
  if (pathlen == 0 || contains_nul(path, pathlen)) return push_nil_err(L, "invalid file path");

  tmpPath = (char *)malloc(pathlen + 5);
  if (!tmpPath) return push_nil_err(L, "out of memory");
  memcpy(tmpPath, path, pathlen);
  memcpy(tmpPath + pathlen, ".tmp", 5);

#ifdef _WIN32
  {
    wchar_t *tmpW = NULL, *pathW = NULL;
    FILE *fp = NULL;
    int ok = 0;
    tmpW = u8_to_wide(tmpPath);
    pathW = u8_to_wide(path);
    if (tmpW && pathW) {
      fp = _wfopen(tmpW, L"wb");
      if (fp) {
        size_t written = fwrite(content, 1, clen, fp);
        fflush(fp);
        if (fclose(fp) == 0 && written == clen) ok = 1;
        fp = NULL;
      }
    }
    if (ok && MoveFileExW(tmpW, pathW, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0) {
      free(tmpW); free(pathW); free(tmpPath);
      lua_pushboolean(L, 1);
      return 1;
    }
    if (tmpW) DeleteFileW(tmpW);
    free(tmpW); free(pathW); free(tmpPath);
    return push_nil_err(L, "atomic write failed");
  }
#else
  {
    int fd = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    int failed = 0;
    if (fd < 0) { free(tmpPath); return push_nil_err(L, "cannot open temp file"); }
    while (off < clen) {
      ssize_t w = write(fd, content + off, clen - off);
      if (w > 0) { off += (size_t)w; continue; }
      if (w < 0 && errno == EINTR) continue;
      failed = 1;
      break;
    }
    if (fsync(fd) != 0) failed = 1;
    if (close(fd) != 0) failed = 1;
    if (!failed && rename(tmpPath, path) == 0) {
      chmod(path, 0600);
      free(tmpPath);
      lua_pushboolean(L, 1);
      return 1;
    }
    unlink(tmpPath);
    free(tmpPath);
    return push_nil_err(L, "atomic write failed");
  }
#endif
}

static int l_mkdir(lua_State *L) {
  size_t pathlen;
  const char *path = luaL_checklstring(L, 1, &pathlen);
  if (pathlen == 0 || contains_nul(path, pathlen)) return push_nil_err(L, "invalid directory path");
#ifdef _WIN32
  {
    wchar_t *pw = u8_to_wide(path);
    int rc = pw ? _wmkdir(pw) : -1;
    free(pw);
    if (rc == 0 || errno == EEXIST) { lua_pushboolean(L, 1); return 1; }
    return push_nil_err(L, "mkdir failed");
  }
#else
  {
    int rc = mkdir(path, 0700);
    if (rc == 0 || errno == EEXIST) { lua_pushboolean(L, 1); return 1; }
    return push_nil_err(L, "mkdir failed");
  }
#endif
}

ARK_EXPORT int luaopen_arksylab_kdf(lua_State *L) {
#ifdef _WIN32
  if (!resolve_lua_api()) return 0;
#endif
  lua_createtable(L, 0, 4);
  lua_pushcclosure(L, l_scrypt, 0);
  lua_setfield(L, -2, "scrypt");
  lua_pushcclosure(L, l_random_bytes, 0);
  lua_setfield(L, -2, "random_bytes");
  lua_pushcclosure(L, l_atomic_write, 0);
  lua_setfield(L, -2, "atomic_write");
  lua_pushcclosure(L, l_mkdir, 0);
  lua_setfield(L, -2, "mkdir");
  return 1;
}
