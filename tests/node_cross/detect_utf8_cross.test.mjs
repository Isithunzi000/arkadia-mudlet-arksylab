import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { matchSpeakingLine } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/detect.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const hex = (s) => Buffer.from(s, 'utf8').toString('hex');
const hexBuf = (b) => Buffer.from(b).toString('hex');

function findLua() {
  return process.env.LUA_BIN || join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
}

function runDriver(ops) {
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-detect-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    writeFileSync(inPath, ops.map((o) => o.join('|')).join('\n') + '\n', 'ascii');
    const res = spawnSync(findLua(), [join(ROOT, 'tests', 'lua', 'cross_detect_utf8_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 180000, maxBuffer: 64 * 1024 * 1024,
    });
    assert.equal(res.status, 0, `lua driver failed: ${res.stdout}\n${res.stderr}`);
    const lines = readFileSync(outPath, 'utf8').split('\n').filter((l, i, a) => !(i === a.length - 1 && l === ''));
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

function buildCorpus() {
  const lines = [];
  const verbs = ['mowi', 'mowisz', 'Mowi', 'MOWISZ', 'szepcze', 'szepczesz', 'krzyczy', 'krzyczysz', 'mowiac', 'mowi_x', 'mowisze', 'szepcze1'];
  for (const kl of [0, 1, 2, 60, 119, 120, 121, 125]) {
    for (const ktoChar of ['A', ' ', '\u0105']) {
      const kto = ktoChar.repeat(kl);
      for (const v of verbs) {
        for (const ml of [0, 1, 199, 200, 201, 205]) {
          const mid = 'x'.repeat(ml);
          for (const sep of [': ', ':', ':  ', ' : ', ': \t']) {
            for (const pay of ['abc', ' ', 'ab ba', '', '\u0105\u017c', 'linia\r\n']) {
              lines.push(`${kto} ${v}${mid}${sep}${pay}`);
              lines.push(`${v}${mid}${sep}${pay}`);
            }
          }
        }
      }
    }
  }
  const rng = makeRng(0x77aa11cc);
  const tokens = [
    'mowi', 'mowisz', 'szepcze', 'szepczesz', 'krzyczy', 'krzyczysz', 'Mowi', 'Szepczesz',
    ' ', '  ', ':', ': ', ' : ', 'a', 'x', '\u0105', '\u017c', '\u00e9', '1', '_', '\t', '\r', '\n', '.', '!', '?', 'mowiac', '"', "'",
  ];
  for (let i = 0; i < 12000; i++) {
    let s = '';
    const parts = 1 + (i % 18);
    for (let j = 0; j < parts; j++) s += tokens[rng(64) % tokens.length];
    if (i % 7 === 0) s += ': ';
    if (i % 11 === 0) s = 'Ktos ' + s;
    lines.push(s);
  }
  for (const sep of ['\u2028', '\u2029']) {
    lines.push(`Ktos ${sep} test mowi: ab ab`);
    lines.push(`Ktos mowi mid${sep}more: ab ab`);
    lines.push(`Ktos mowi: ab${sep}cd`);
    lines.push(`Ktos mowi: ${sep}ab`);
  }
  return lines;
}

test('cross JS vs Lua: matchSpeakingLine parity on structured and random soup corpus', () => {
  const corpus = buildCorpus();
  for (let base = 0; base < corpus.length; base += 20000) {
    const slice = corpus.slice(base, base + 20000);
    const ops = slice.map((l) => ['match', hex(l)]);
    const out = runDriver(ops);
    for (let i = 0; i < slice.length; i++) {
      const exp = matchSpeakingLine(slice[i]);
      const got = out[i] === 'nil' ? null : JSON.parse(out[i]);
      assert.deepEqual(got, exp, `mismatch at corpus index ${base + i}: ${JSON.stringify(slice[i])}`);
    }
  }
});

test('cross JS vs Lua: utf8.decodeLossy parity with WHATWG TextDecoder', () => {
  const rng = makeRng(0x33445566);
  const bufs = [];
  const directed = [
    [0xef, 0xbb, 0xbf], [0xef, 0xbb, 0xbf, 0xef, 0xbb, 0xbf], [0xef, 0xbb],
    [0xf4, 0x90, 0x80, 0x80], [0xed, 0xa0, 0x80], [0xe0, 0x9f, 0xbf], [0xc0, 0xaf], [0xc1, 0xbf],
    [0xe2, 0x82], [0xf0, 0x9f, 0x98], [0xf0, 0x80, 0x80, 0x80], [0xf5, 0x80, 0x80, 0x80], [0xff, 0xfe],
    [0xef, 0xbf, 0xbd], [0xe2, 0x82, 0x41], [0xf0, 0x9f, 0x41, 0x42], [0xe0, 0xa0, 0x41],
  ];
  for (const d of directed) bufs.push(Uint8Array.from(d));
  for (let i = 0; i < 4000; i++) {
    const len = rng(64) % 48;
    const b = new Uint8Array(len);
    for (let j = 0; j < len; j++) {
      if (i % 3 === 0) {
        const pool = [0x00, 0x7f, 0x80, 0x8f, 0x90, 0x9f, 0xa0, 0xbf, 0xc0, 0xc2, 0xdf, 0xe0, 0xed, 0xee, 0xef, 0xf0, 0xf4, 0xf5, 0xff];
        b[j] = pool[rng(64) % pool.length];
      } else {
        b[j] = rng(64) % 256;
      }
    }
    bufs.push(b);
  }
  const dec = new TextDecoder('utf-8', { fatal: false });
  const ops = bufs.map((b) => ['utf8', hexBuf(b)]);
  const out = runDriver(ops);
  for (let i = 0; i < bufs.length; i++) {
    const exp = Buffer.from(dec.decode(bufs[i]), 'utf8').toString('hex');
    assert.equal(out[i], exp, `utf8 mismatch at buffer ${i}: ${hexBuf(bufs[i])}`);
  }
});
