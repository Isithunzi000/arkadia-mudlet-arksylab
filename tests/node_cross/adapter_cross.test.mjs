import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';
import * as sendJs from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/index.js';
import { arkadiaProfile } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/profile/arkadia.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

async function loadWwwRef() {
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-www-ref-'));
  try {
    const vendorUrl = pathToFileURL(join(ROOT, 'vendor_cache', 'arksylab-js', 'packages', 'arksylab-js', 'src', 'index.js')).href;
    writeFileSync(join(dir, 'engine.js'), `import * as vendor from '${vendorUrl}';\nexport { vendor as engine };\nexport const profile = vendor.arkadiaProfile;\nexport const tables = vendor.loadDefaultDialects();\nexport const codec = vendor.createCodec({ tables, profile });\n`, 'utf8');
    for (const name of ['send.js', 'receive.js']) {
      const src = readFileSync(join(ROOT, 'tests', 'vectors', 'www_ref', name + '.txt'), 'utf8');
      writeFileSync(join(dir, name), src, 'utf8');
    }
    const sMod = await import(pathToFileURL(join(dir, 'send.js')).href);
    const rMod = await import(pathToFileURL(join(dir, 'receive.js')).href);
    return { ...sMod, ...rMod };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const refWww = await loadWwwRef();
const {
  decideSend: decideSendJs, NO_CONTENT_MSG: JS_NO_CONTENT, TARGET_REFUSAL_MSG: JS_TARGET_REFUSAL,
  decideSpeechLine: decideSpeechLineJs,
} = refWww;
const NO_CONTENT_ASCII = 'Brak tresci wiadomosci - nic nie wyslano.';
const TARGET_REFUSAL_ASCII = 'Nie rozpoznano odbiorcy lub brak tresci wiadomosci - nic nie wyslano.';

function asciiFold(s) {
  if (typeof s !== 'string') return s;
  return s.replace(/\u2014/g, '-').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
}

function runDriver(ops) {
  const luaBin = process.env.LUA_BIN || join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-adapter-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    const text = ops.map(([op, obj]) => `${op}|${Buffer.from(JSON.stringify(obj), 'utf8').toString('hex')}`).join('\n') + '\n';
    writeFileSync(inPath, text, 'ascii');
    const res = spawnSync(luaBin, [join(ROOT, 'tests', 'lua', 'cross_adapter_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 180000, maxBuffer: 128 * 1024 * 1024,
    });
    assert.equal(res.status, 0, `lua driver failed: ${res.stderr}`);
    const lines = readFileSync(outPath, 'utf8').split('\n').filter(Boolean).map((h) => JSON.parse(Buffer.from(h, 'hex').toString('utf8')));
    assert.equal(lines.length, ops.length);
    return lines;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function rngSeq(seed) {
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

test('cross www JS vs Lua adapter: decideSend on 4000 structured/random cases', () => {
  const key = new Uint8Array(32).fill(5);
  const objects = [
    { num: 101, desc: 'szary dziarski czlowiek' },
    { num: 102, desc: 'mlody wysoki elf' },
    { num: 103, desc: 'stary karczmarz' },
    { num: 104, desc: 'wielkouchy cichy elf' },
    { num: 900, desc: 'wlasna postac', avatar: true },
  ];
  const odmForms = {
    'szary dziarski czlowiek': { cases: { Mianownik: 'szary dziarski czlowiek', Dopelniacz: 'szarego dziarskiego czlowieka', Celownik: 'szaremu dziarskiemu czlowiekowi' }, keywords: ['karczmarz', 'wlasciciel'] },
  };
  const jsDeps = {
    profile: arkadiaProfile, codec: sendJs.createCodec({ tables: sendJs.loadDefaultDialects(), profile: arkadiaProfile }),
    getObjects: () => objects, getOdmianaForms: (d) => odmForms[d],
    hasPassphrase: () => true, getKey: () => key, getDialectId: () => 0,
    sendQuiet: () => true, outputPrint: () => {},
  };
  const argsList = ['', '   ', 'powiedz hej', 'powiedz do karczmarza tresc', 'powiedz do ob_102 tresc obca',
    'szepnij karczmarzowi cicho', 'szepnij szaremu dziarskiemu czlowiekowi witaj', 'szepnij @1 at', 'szepnij ob_101 a',
    'powiedz DO karczmarza t', 'ppowiedz wesolo do karczmarza czesc', 'ppowiedz wesolo proba bez do',
    'pkrzyknij glosno uwaga', 'pkrzyknij', "' sklejony", '"wesolo do karczmarza t', 'krzyknij halo',
    'szepnij wielkouchemu cichemu elfowi halo swiat', 'powiedz do karcz;t tresc', 'ppowiedz wes;olo do karcz t'];
  const prefixes = ['powiedz ', 'szepnij ', 'krzyknij ', 'ppowiedz ', 'pkrzyknij ', "' ", '" '];
  const words = ['karczmarz', 'starego', 'ob_102', '@1', 'do', 'wesolo', 'halo', 'cicho', 'elfa', 'a;b'];
  let seed = 987654321;
  const rnd = (n) => { seed = (Math.imul(seed, 1103515245) + 12345) >>> 0; return seed % n; };
  for (let i = 0; i < 4000; i++) {
    let a = prefixes[rnd(prefixes.length)];
    const cnt = 1 + rnd(5);
    for (let j = 0; j < cnt; j++) a += (j ? ' ' : '') + words[rnd(words.length)];
    argsList.push(a);
  }
  const ops = [], jsResults = [];
  argsList.forEach((argsText, i) => {
    for (const mode of ['open', 'keyed']) {
      ops.push(['decideSend', { argsText, mode, objects, forms: odmForms, hasPassphrase: true, keyHex: Buffer.from(key).toString('hex'), dialectId: 0, rngSeed: i + 1 }]);
      jsResults.push({ mode, res: decideSendJs(argsText, mode, jsDeps) });
    }
  });
  const CH = 2000;
  for (let base = 0; base < ops.length; base += CH) {
    const gotChunk = runDriver(ops.slice(base, base + CH));
    for (let i = 0; i < gotChunk.length; i++) {
      const got = gotChunk[i];
      const { mode, res: exp } = jsResults[base + i];
      assert.equal(got.kind, exp.kind, `kind mismatch on ${JSON.stringify(ops[base + i][1].argsText)}`);
      if (exp.kind === 'refuse') {
        const expMsg = exp.message === JS_NO_CONTENT ? NO_CONTENT_ASCII : exp.message === JS_TARGET_REFUSAL ? TARGET_REFUSAL_ASCII : asciiFold(exp.message);
        assert.equal(got.message, expMsg, `refusal message mismatch: ${got.message} vs ${expMsg}`);
      } else {
        assert.equal(got.recipient ?? null, exp.recipient ?? null);
        assert.equal(got.carrier, exp.carrier);
        assert.equal(got.adverb ?? null, exp.adverb ?? null);
        assert.equal(got.text, exp.text);
        if (mode === 'open') {
          assert.equal(got.command, exp.command, 'open game command byte mismatch');
        } else {
          const dec = jsDeps.codec.decodePayload(got.wire, { key, defaultDialectId: 0 });
          assert.ok(dec, 'Lua keyed wire must decode in JS');
          assert.equal(dec.text, exp.text);
          assert.equal(dec.mode, 'keyed');
        }
      }
    }
  }
});

test('cross www JS vs Lua adapter: decideSpeechLine parity on encoded lines', () => {
  const codec = sendJs.createCodec({ tables: sendJs.loadDefaultDialects(), profile: arkadiaProfile });
  const key = new Uint8Array(32).fill(9);
  const cases = [];
  const texts = ['Czesc Alabaster', 'zolw i zaba', '<b>pogrubione</b> & "cudzyslow"', 'x'.repeat(1200)];
  texts.forEach((t, ti) => {
    for (let d = 0; d < 8; d += 3) {
      const open = codec.encodeForSend(t, { mode: 'open', dialectId: d });
      cases.push({ line: `Alabaster mowi do ciebie: ${open.wire}`, keyHex: '' });
      cases.push({ line: `Mowisz: ${open.wire}`, keyHex: '' });
      cases.push({ line: `X mowi: ${open.wire.slice(0, -2)}zz`, keyHex: '' });
      const keyed = codec.encodeForSend(t, { mode: 'keyed', dialectId: d, key, rng: rngSeq(100 + ti * 10 + d) });
      cases.push({ line: `Alabaster szepcze: ${keyed.wire}`, keyHex: Buffer.from(key).toString('hex') });
      cases.push({ line: `Alabaster szepcze: ${keyed.wire}`, keyHex: '' });
    }
  });
  for (const junk of ['', 'X mowi:', 'Zwykly tekst', 'Mowisz: babababa babababa']) cases.push({ line: junk, keyHex: '' });
  const ops = cases.map((c) => ['decideSpeechLine', { lineHex: Buffer.from(c.line, 'utf8').toString('hex'), keyHex: c.keyHex, dialectId: 0 }]);
  const got = runDriver(ops);
  for (let i = 0; i < cases.length; i++) {
    const c = cases[i];
    const k = c.keyHex ? Buffer.from(c.keyHex, 'hex') : null;
    const exp = decideSpeechLineJs(c.line, {
      getKey: () => k, getDialectId: () => 0, getColors: () => ({ open: '#35c4ff', keyed: '#b48cff' }),
    });
    assert.deepEqual(got[i], exp, `receive verdict mismatch on case ${i}`);
  }
});
