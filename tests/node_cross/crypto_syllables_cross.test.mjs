import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import {
  chacha20, poly1305, hmacSha256, chacha20Poly1305Encrypt, chacha20Poly1305Decrypt,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/crypto.js';
import {
  loadDefaultDialects, bytesToSyllables, syllablesToBytes,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/syllables.js';
import {
  crc8, encodeFrame, decodeFrame, maxContentBytes,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/frame.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const hex = (b) => Buffer.from(b).toString('hex');
const unhex = (s) => new Uint8Array(Buffer.from(s, 'hex'));

function findLua() {
  if (process.env.LUA_BIN) return process.env.LUA_BIN;
  const local = join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
  return local;
}

function runLuaOps(ops) {
  const luaBin = findLua();
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-core-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    writeFileSync(inPath, ops.map((o) => o.join('|')).join('\n') + '\n', 'ascii');
    const res = spawnSync(luaBin, [join(ROOT, 'tests', 'lua', 'cross_core_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 120000,
    });
    assert.equal(res.status, 0, `lua driver failed: ${res.stdout}\n${res.stderr}`);
    const lines = readFileSync(outPath, 'utf8').split('\n').filter((l, i, a) => !(i === a.length - 1 && l === '')).map((l) => l.replace(/\r$/, ''));
    assert.equal(lines.length, ops.length, 'driver output line count');
    return lines;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function makeRng(seed) {
  let s = seed >>> 0;
  return (n) => {
    const out = new Uint8Array(n);
    for (let i = 0; i < n; i++) {
      s ^= s << 13; s ^= s >>> 17; s ^= s << 5; s >>>= 0;
      out[i] = s & 0xff;
    }
    return out;
  };
}

test('cross JS vs Lua: syllables packing and strict decoding parity', () => {
  const tables = loadDefaultDialects();
  const rng = makeRng(0x12345678);
  const ops = [];
  const expected = [];
  for (let i = 0; i < 300; i++) {
    const d = i % 8;
    const bytes = rng((i * 7) % 300);
    ops.push(['bytesToSyll', hex(bytes), String(d)]);
    expected.push(hex(Buffer.from(bytesToSyllables(bytes, tables.byId[d]), 'utf8')));
    const wire = bytesToSyllables(bytes, tables.byId[d]);
    ops.push(['sylToBytes', hex(Buffer.from(wire, 'utf8')), String(d)]);
    const back = syllablesToBytes(wire, tables.byId[d]);
    expected.push(hex(Buffer.from(back.bytes)) + ':' + back.leftoverBits);
    // corrupt padding or word structure
    const bad = wire + (i % 2 === 0 ? ' zz' : '  ');
    ops.push(['sylToBytes', hex(Buffer.from(bad, 'utf8')), String(d)]);
    let expBad = 'ERR';
    try {
      const b2 = syllablesToBytes(bad, tables.byId[d]);
      expBad = hex(Buffer.from(b2.bytes)) + ':' + b2.leftoverBits;
    } catch { expBad = 'ERR'; }
    expected.push(expBad);
  }
  assert.deepEqual(runLuaOps(ops), expected);
});

test('cross JS vs Lua: poly1305, chacha20, hmacSha256 and AEAD parity on random buffers', () => {
  const rng = makeRng(0x9abcdef0);
  const ops = [];
  const expected = [];
  for (let i = 0; i < 200; i++) {
    const m = rng(i % 67); // covers all mod 16 lengths repeatedly
    const pk = rng(32);
    ops.push(['poly1305', hex(m), hex(pk)]);
    expected.push(hex(poly1305(m, pk)));

    const key = rng(32);
    const nonce = rng(12);
    const data = rng((i * 37) % 600);
    const ctr = i === 0 ? 0xffffffff : (i % 7);
    ops.push(['chacha20', hex(key), hex(nonce), hex(data), String(ctr)]);
    expected.push(hex(chacha20(key, nonce, data, ctr)));

    const hk = rng(i % 130); // keys both below and above 64-byte block
    ops.push(['hmac', hex(hk), hex(data)]);
    expected.push(hex(hmacSha256(hk, data)));

    const aad = rng(i % 35);
    const out = chacha20Poly1305Encrypt(key, nonce, data, aad);
    ops.push(['aeadEnc', hex(key), hex(nonce), hex(data), hex(aad)]);
    expected.push(hex(out));
    ops.push(['aeadDec', hex(key), hex(nonce), hex(out), hex(aad)]);
    expected.push(hex(data));
  }
  assert.deepEqual(runLuaOps(ops), expected);
});

test('cross JS vs Lua: crc8 and frame encode/decode interoperability', () => {
  const rng = makeRng(0x5555aaaa);
  const key = rng(32);
  const ops = [];
  const expected = [];
  for (let i = 0; i < 60; i++) {
    const payload = rng(i === 0 ? 0 : (i * 29) % maxContentBytes('keyed'));
    ops.push(['crc8', hex(payload)]);
    expected.push('NUM:' + crc8(payload));

    const of = encodeFrame({ dialectId: i % 8, mode: 'open', content: payload });
    ops.push(['decodeFrameOpen', hex(of)]);
    expected.push(hex(payload));
    ops.push(['encodeFrameOpen', String(i % 8), hex(payload)]);
    expected.push(hex(of));

    const nonce = rng(12);
    const kf = encodeFrame({ dialectId: i % 8, mode: 'keyed', content: payload, key, rng: () => nonce });
    ops.push(['decodeFrameKeyed', hex(kf), hex(key)]);
    expected.push(hex(payload));
    ops.push(['encodeFrameKeyed', String(i % 8), hex(key), hex(nonce), hex(payload)]);
    expected.push(hex(kf));
  }
  assert.deepEqual(runLuaOps(ops), expected);
});
