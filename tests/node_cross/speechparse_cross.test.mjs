import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { arkadiaProfile } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/profile/arkadia.js';
import { matchAdverbPrefix, parseSpeechFrame } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/speechparse.js';
import { pickTarget, wordsMatch, adjectiveWordsMatch } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/targetparse.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const shared = JSON.parse(readFileSync(join(ROOT, 'tests', 'vectors', 'speech-vectors.json'), 'utf8'));

function runDriver(ops) {
  const luaBin = process.env.LUA_BIN || join(ROOT, 'build', 'lua515', 'lua');
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-speech-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    const text = ops.map(([op, obj]) => `${op}|${Buffer.from(JSON.stringify(obj), 'utf8').toString('hex')}`).join('\n') + '\n';
    writeFileSync(inPath, text, 'ascii');
    const res = spawnSync(luaBin, [join(ROOT, 'tests', 'lua', 'cross_speech_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 180000, maxBuffer: 256 * 1024 * 1024,
    });
    assert.equal(res.status, 0, `lua driver failed: ${res.stderr}`);
    const lines = readFileSync(outPath, 'utf8').split('\n').filter(Boolean).map((h) => JSON.parse(Buffer.from(h, 'hex').toString('utf8')));
    assert.equal(lines.length, ops.length);
    return lines;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function assertBatch(ops, jsResults) {
  const CH = 2000;
  for (let base = 0; base < ops.length; base += CH) {
    const gotChunk = runDriver(ops.slice(base, base + CH));
    for (let i = 0; i < gotChunk.length; i++) {
      assert.deepEqual(gotChunk[i], jsResults[base + i], `cross mismatch on op ${base + i}: ${JSON.stringify(ops[base + i][1]).slice(0, 160)}`);
    }
  }
}

test('cross JS vs Lua: parseSpeechFrame and matchAdverbPrefix on shared vectors and all 1274 adverbs/prefixes', () => {
  const ops = [];
  const jsResults = [];
  for (const v of shared.frames) {
    ops.push(['parseFrame', { argsText: v.argsText }]);
    jsResults.push(parseSpeechFrame(arkadiaProfile, v.argsText));
  }
  for (const entry of arkadiaProfile.adverbs) {
    const tokens = entry.split(' ');
    for (const prefixLen of [1, 2, 3, 4]) {
      const shortEntry = tokens.map((w) => w.slice(0, prefixLen)).join(' ');
      for (const suffix of ['', ' witaj', ' do siebie czesc']) {
        const argsText = 'ppowiedz ' + shortEntry + suffix;
        ops.push(['parseFrame', { argsText }]);
        jsResults.push(parseSpeechFrame(arkadiaProfile, argsText));
        ops.push(['matchAdverb', { tokens: (shortEntry + suffix).trim().split(/\s+/) }]);
        jsResults.push(matchAdverbPrefix(arkadiaProfile, (shortEntry + suffix).trim().split(/\s+/)));
      }
    }
    ops.push(['parseFrame', { argsText: 'pkrzyknij ' + entry }]);
    jsResults.push(parseSpeechFrame(arkadiaProfile, 'pkrzyknij ' + entry));
    ops.push(['parseFrame', { argsText: '"' + entry + ' witaj' }]);
    jsResults.push(parseSpeechFrame(arkadiaProfile, '"' + entry + ' witaj'));
  }
  // Custom profile override passed through JSON
  const customProfile = {
    carrierCommands: ['say'], sendPrefixes: { open: 'as', keyed: 'ash' },
    adverbs: ['loudly', 'quietly'], adverbMinAbbrLength: 4, adverbNoneToken: '.',
    adverbCarriers: ['say', '"'], adverbOptionalCarriers: ['say', '"'],
  };
  for (const argsText of ['say quietly now', 'say qui now', 'say qui', 'say . hi', 'say do bob hi', 'say', 'hi there']) {
    ops.push(['parseFrame', { profile: customProfile, argsText }]);
    jsResults.push(parseSpeechFrame(customProfile, argsText));
  }
  assertBatch(ops, jsResults);
});

test('cross JS vs Lua: pickTarget and wordsMatch on shared vectors, Polish diacritics and surrogate pairs', () => {
  const ops = [];
  const jsResults = [];
  for (const v of shared.targets) {
    const deps = { getObjects: () => v.objects, getOdmianaForms: (k) => v.odmiana[k] };
    const jsRes = pickTarget(v.text, v.preferCase, v.allowSingleWordFallback, deps, { allowShortcuts: v.allowShortcuts });
    const norm = { target: jsRes.target ?? null, content: jsRes.content ?? null, error: jsRes.error ?? null };
    ops.push(['pickTarget', {
      text: v.text, preferCase: v.preferCase, allowSingleWordFallback: v.allowSingleWordFallback,
      allowShortcuts: v.allowShortcuts, objects: v.objects, odmiana: v.odmiana,
    }]);
    jsResults.push(norm);
  }
  const L_up = '\u0141', l_up = '\u0142', c_up = '\u0106', c_low = '\u0107', a_up = '\u0104', a_low = '\u0105';
  const words = ['\u0141adny \u015bwietlik', '\u0141adnego \u015bwietlika', c_up + 'yby ' + a_up, c_low + 'ybi ' + a_low, 'duzy', 'duzego', '\u{1F600}abc', '\u{1F600}abd', '\u{1F600}abcd', '\u{1F600}abc\u{1F600}'];
  for (const a of words) {
    for (const b of words) {
      ops.push(['wordsMatch', { a, b }]);
      jsResults.push({ strict: wordsMatch(a, b), adj: adjectiveWordsMatch(a, b) });
    }
  }
  // Diacritic descriptions target spans
  const diacObjs = [{ num: 5, desc: L_up + 'adny ' + c_up + 'ichy mezczyzna' }];
  for (const text of [L_up + 'adnego ' + c_low + 'ichego mezczyzny czesc', c_low + 'ichego mezczyzny czesc']) {
    const v = { text, preferCase: 'Dopelniacz', allowSingleWordFallback: true, allowShortcuts: false, objects: diacObjs, odmiana: {} };
    const deps = { getObjects: () => v.objects, getOdmianaForms: () => undefined };
    const jsRes = pickTarget(text, 'Dopelniacz', true, deps, {});
    ops.push(['pickTarget', v]);
    jsResults.push({ target: jsRes.target ?? null, content: jsRes.content ?? null, error: jsRes.error ?? null });
  }
  assertBatch(ops, jsResults);
});
