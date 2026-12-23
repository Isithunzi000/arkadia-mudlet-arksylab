import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import {
  LOCALES, MESSAGES, resolveLocale, translate, plural,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/messages.js';
import {
  commandName, matchCommand, parseColorsArgs, parseWidthArgs, parseEchoArgs,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/commands.js';
import {
  checkCarrier, checkSend, buildSendLine,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/sendcheck.js';
import {
  createWidthState, reduceWidth,
} from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/width.js';
import { arkadiaProfile, genericProfile } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/index.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

function findLua() {
  return process.env.LUA_BIN || join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
}

function runDriver(ops) {
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-msg-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    const text = ops.map((o) => (o[0] === 'raw' ? o[1] : `${o[0]}|${JSON.stringify(o[1])}`)).join('\n') + '\n';
    writeFileSync(inPath, text, 'utf8');
    const res = spawnSync(findLua(), [join(ROOT, 'tests', 'lua', 'cross_messages_width_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 180000, maxBuffer: 128 * 1024 * 1024,
    });
    assert.equal(res.status, 0, `lua driver failed: ${res.stdout}\n${res.stderr}`);
    const lines = readFileSync(outPath, 'utf8').split('\n').filter((l, i, a) => !(i === a.length - 1 && l === ''));
    return lines;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('cross JS vs Lua: translate and plural parity across all catalog keys and locales', () => {
  const keys = [...new Set([...Object.keys(MESSAGES.en), ...Object.keys(MESSAGES.pl), '__missing__'])];
  const locales = [undefined, 'en', 'pl', 'PL', 'de'];
  const paramsList = [
    {},
    { dialect: 'elf', carriers: 'szepnij, powiedz', state: 'on', token: 'x', mode: 'keyed', max: 1214, actual: 5000, valid: 'a b', recipient: 'Alabaster', passState: 'set', open: '#1', keyed: '#2', value: 80, original: 80, current: 80, cmd: '/arksylab', sub: 'width', autoValue: 0 },
  ];
  const ops = [], exp = [];
  for (const key of keys) {
    for (const locale of locales) {
      for (const params of paramsList) {
        ops.push(['translate', { key, params, locale: locale ?? null }]);
        try {
          const r = translate(key, params, locale);
          exp.push(r === null ? '"NULL"' : JSON.stringify(r));
        } catch { exp.push('"THROW"'); }
      }
    }
  }
  const forms = { en: ['m', 'ms'], pl: ['j', 'p', 'm'] };
  for (const loc of ['en', 'pl', 'de']) {
    for (let n = 0; n <= 250; n++) {
      ops.push(['plural', { locale: loc, n, forms: loc === 'en' ? forms.en : forms.pl }]);
      exp.push(JSON.stringify(plural(loc, n, loc === 'en' ? forms.en : forms.pl)));
    }
  }
  assert.deepEqual(runDriver(ops), exp);
});

test('cross JS vs Lua: command parsers and sendcheck parity', () => {
  const ops = [], exp = [];
  const tokenLists = [[], ['reset'], ['RESET'], ['otwarte'], ['haslowe'], ['open'], ['keyed'], ['otwarte', '#A1B2C3'], ['keyed', '#zzzzzz'], ['otwarte', 'red'], ['zielone'], ['auto'], ['AUTO'], ['on'], ['ON'], ['Off'], ['on', 'extra'], ['foo', 'bar']];
  const fns = ['parseColorsArgs', 'parseWidthArgs', 'parseEchoArgs'];
  for (const fn of fns) {
    for (const toks of tokenLists) {
      ops.push(['cmd', { fn, args: toks }]);
      const mapFn = { parseColorsArgs, parseWidthArgs, parseEchoArgs }[fn];
      exp.push(JSON.stringify(mapFn(toks)));
    }
  }
  const sendOps = [], sendExp = [];
  for (const carrier of arkadiaProfile.carrierCommands.concat(['krzycz', 'POWIEDZ', 'nope'])) {
    for (const mode of ['open', 'keyed']) {
      for (const hasPassphrase of [true, false]) {
        const args = { carrier, text: 'abc'.repeat(mode === 'open' ? 400 : 300), mode, hasPassphrase };
        const jsArgs = { profile: arkadiaProfile, ...args };
        sendOps.push(['send', { fn: 'checkSend', profileName: 'ark', args }]);
        try { sendExp.push(JSON.stringify(checkSend(jsArgs))); } catch { sendExp.push('"THROW"'); }
      }
    }
  }
  for (const carrier of ['powiedz', 'ppowiedz', 'pkrzyknij', '"', 'szepnij']) {
    for (const adverb of [null, '', 'wesolo']) {
      const args = { mode: 'open', carrier, adverb, recipient: 'do alabaster', wire: 'baba' };
      const opts = { profile: arkadiaProfile, ...args };
      sendOps.push(['send', { fn: 'buildSendLine', profileName: 'ark', args }]);
      try { sendExp.push(JSON.stringify(buildSendLine(opts))); } catch { sendExp.push('"THROW"'); }
    }
  }
  const cmdOut = runDriver(ops);
  assert.equal(cmdOut.length, exp.length);
  for (let i = 0; i < cmdOut.length; i++) assert.deepEqual(JSON.parse(cmdOut[i]), JSON.parse(exp[i]), `cmd case ${i}`);
  const res = runDriver(sendOps);
  assert.equal(res.length, sendExp.length);
  for (let i = 0; i < res.length; i++) {
    if (sendExp[i] === '"THROW"') assert.equal(res[i], '"THROW"', `send throw case ${i}`);
    else assert.deepEqual(JSON.parse(res[i]), JSON.parse(sendExp[i]), `send case ${i}`);
  }
});

test('cross JS vs Lua: width reducer parity on 24000 random event transitions', () => {
  const rngState = { s: 123456789 };
  const rnd = (n) => {
    rngState.s ^= rngState.s << 13; rngState.s ^= rngState.s >>> 17; rngState.s ^= rngState.s << 5; rngState.s >>>= 0;
    return rngState.s % n;
  };
  const ops = [], expectedStreams = [];
  const sessions = [];
  for (let sess = 0; sess < 300; sess++) {
    const profileName = sess % 3 === 0 ? 'gen' : 'ark';
    const stored = { mode: rnd(4) === 0 ? 'off' : 'auto', originalWidth: rnd(3) === 0 ? null : [0, 40, 80, 100][rnd(4)] };
    const events = [];
    for (let step = 0; step < 80; step++) {
      const kind = rnd(8);
      if (kind === 0) events.push({ type: 'start' });
      else if (kind === 1 || kind === 2) {
        const pkg = ['char.options', 'Char.Options', 'char.info', 'other'][rnd(4)];
        const payload = rnd(5) === 0 ? { autocorrect: 1 } : { screen_width: [0, 40, 80, 120, -1, '80'][rnd(6)] };
        events.push({ type: 'gmcp', package: pkg, payload });
      } else if (kind === 3) events.push({ type: 'command', action: ['auto', 'reset', 'status', 'bogus'][rnd(4)] });
      else if (kind === 4) events.push({ type: 'read-timeout' });
      else if (kind === 5) events.push({ type: 'set-timeout' });
      else events.push({ type: 'other-event' });
    }
    ops.push(['widthRun', { profileName, stored, events }]);
    sessions.push({ profileName, stored, events });
  }
  // Run once per session and group output lines
  const flat = runDriver(ops);
  let cursor = 0;
  const norm = (x) => JSON.parse(JSON.stringify(x, (k, v) => (v === null ? undefined : v)));
  for (const { profileName, stored, events } of sessions) {
    const prof = profileName === 'gen' ? genericProfile : arkadiaProfile;
    let s = createWidthState(prof, stored);
    for (let i = 0; i < events.length; i++) {
      const r = reduceWidth(s, events[i]);
      s = r.state;
      const line = flat[cursor++];
      const got = JSON.parse(line);
      assert.deepEqual(got, norm({ state: r.state, effects: r.effects }), `width transition mismatch session profile=${profileName} event=${i}`);
    }
  }
  assert.equal(cursor, flat.length);
});
