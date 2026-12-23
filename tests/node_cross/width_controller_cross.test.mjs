import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

async function loadWwwWidthRef() {
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-www-width-ref-'));
  const vendorUrl = pathToFileURL(join(ROOT, 'vendor_cache', 'arksylab-js', 'packages', 'arksylab-js', 'src', 'index.js')).href;
  writeFileSync(join(dir, 'engine.js'), `import * as vendor from '${vendorUrl}';\nexport { vendor as engine };\nexport const profile = vendor.arkadiaProfile;\n`, 'utf8');
  writeFileSync(join(dir, 'state.js'), `export const STORAGE_KEYS = { width: 'width' };\n`, 'utf8');
  const src = readFileSync(join(ROOT, 'tests', 'vectors', 'www_ref', 'widthController.js.txt'), 'utf8');
  writeFileSync(join(dir, 'widthController.js'), src, 'utf8');
  const mod = await import(pathToFileURL(join(dir, 'widthController.js')).href);
  return { createWidthController: mod.createWidthController, cleanup: () => rmSync(dir, { recursive: true, force: true }) };
}

const ref = await loadWwwWidthRef();
process.on('exit', () => { try { ref.cleanup(); } catch {} });

function makeClock() {
  let nextId = 1, now = 0;
  const timers = new Map();
  return {
    setTimeout(fn, ms) { const id = nextId++; timers.set(id, { fn, due: now + ms }); return id; },
    clearTimeout(id) { timers.delete(id); },
    advance(ms) {
      const target = now + ms;
      for (let guard = 0; guard < 1000; guard++) {
        const due = [...timers.entries()].filter(([, t]) => t.due <= target).sort((a, b) => a[1].due - b[1].due || a[0] - b[0]);
        if (!due.length) break;
        const [id, t] = due[0];
        timers.delete(id);
        now = t.due;
        t.fn();
        if (guard === 999) throw new Error('timer loop runaway');
      }
      now = target;
    },
    activeCount: () => timers.size,
  };
}

function runScenarioJs(d) {
  const clock = makeClock();
  const trace = [];
  const listeners = new Set();
  const storage = { width: d.initial === undefined || d.initial === null ? undefined : structuredClone(d.initial) };
  const store = {
    get: (k, def) => (storage[k] !== undefined ? structuredClone(storage[k]) : def),
    set: (k, v) => {
      storage[k] = structuredClone(v);
      trace.push({ op: 'persist', key: k, mode: v.mode, originalWidth: v.originalWidth ?? null });
      return true;
    },
  };
  const deps = {
    store, clock,
    sendQuiet(cmd) { trace.push({ op: 'send-command', command: cmd }); return true; },
    outputPrint(text) { trace.push({ op: 'print', text }); },
    requestGmcp(pkg) { trace.push({ op: 'gmcp-request', package: pkg }); return true; },
    subscribeGmcpOptions(fn) { listeners.add(fn); return () => { listeners.delete(fn); }; },
  };
  const ctrl = ref.createWidthController(deps);
  const snaps = [];
  for (const step of d.steps) {
    if (step.kind === 'start') ctrl.start();
    else if (step.kind === 'emit') {
      for (const fn of [...listeners]) fn(structuredClone(step.payload === undefined ? null : step.payload));
    } else if (step.kind === 'advance') clock.advance(step.ms || 0);
    else if (step.kind === 'command') ctrl.command(step.action);
    else if (step.kind === 'destroy') ctrl.destroy();
    else throw new Error('bad step kind ' + step.kind);
    const st = ctrl.getState();
    snaps.push({
      mode: st.mode,
      originalWidth: st.originalWidth ?? null,
      lastKnownWidth: st.lastKnownWidth ?? null,
      pendingInternal: st.pendingInternal ?? null,
      pendingRead: !!st.pendingRead,
      timers: clock.activeCount(),
      listeners: listeners.size,
    });
  }
  ctrl.destroy();
  return { trace, snaps };
}

function runDriverLua(ops) {
  const luaBin = process.env.LUA_BIN || join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-width-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    const text = ops.map((obj) => `widthRun|${Buffer.from(JSON.stringify(obj), 'utf8').toString('hex')}`).join('\n') + '\n';
    writeFileSync(inPath, text, 'ascii');
    const res = spawnSync(luaBin, [join(ROOT, 'tests', 'lua', 'cross_width_controller_driver.lua'), ROOT, inPath, outPath], {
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

function makeRng(seed) {
  let s = seed >>> 0;
  return () => {
    s ^= s << 13; s ^= s >>> 17; s ^= s << 5; s >>>= 0;
    return s / 4294967296;
  };
}

test('cross widthController: hand-crafted lifecycle scenarios match www JS trace and state snapshots', () => {
  const cases = [
    { initial: null, steps: [{ kind: 'start' }, { kind: 'emit', payload: { screen_width: 80 } }, { kind: 'emit', payload: { screen_width: 0 } }, { kind: 'command', action: 'status' }, { kind: 'command', action: 'reset' }] },
    { initial: { mode: 'auto', originalWidth: 90 }, steps: [{ kind: 'start' }, { kind: 'emit', payload: { screen_width: 0 } }, { kind: 'command', action: 'reset' }, { kind: 'emit', payload: { screen_width: 40 } }] },
    { initial: { mode: 'off', originalWidth: 110 }, steps: [{ kind: 'start' }, { kind: 'emit', payload: { screen_width: 100 } }, { kind: 'command', action: 'auto' }, { kind: 'emit', payload: { screen_width: 0 } }] },
    { initial: null, steps: [{ kind: 'start' }, { kind: 'advance', ms: 1999 }, { kind: 'advance', ms: 1 }, { kind: 'advance', ms: 2000 }, { kind: 'emit', payload: { screen_width: 75 } }] },
    { initial: { mode: 'auto', originalWidth: 120 }, steps: [{ kind: 'start' }, { kind: 'emit', payload: { screen_width: 120 } }, { kind: 'advance', ms: 2000 }, { kind: 'advance', ms: 2000 }, { kind: 'advance', ms: 2000 }] },
    { initial: null, steps: [{ kind: 'start' }, { kind: 'emit', payload: { screen_width: 80 } }, { kind: 'destroy' }, { kind: 'emit', payload: { screen_width: 0 } }, { kind: 'command', action: 'auto' }, { kind: 'advance', ms: 10000 }, { kind: 'start' }] },
    { initial: null, steps: [{ kind: 'start' }, { kind: 'emit', payload: { autocorrect: 0 } }, { kind: 'emit', payload: { screen_width: [0, 40] } }, { kind: 'emit', payload: { screen_width: -5 } }, { kind: 'emit', payload: { screen_width: 80.5 } }, { kind: 'emit', payload: null }, { kind: 'emit', payload: 'tekst' }] },
  ];
  const luaOut = runDriverLua(cases);
  for (let i = 0; i < cases.length; i++) {
    assert.deepEqual(luaOut[i], runScenarioJs(cases[i]), 'scenario mismatch at index ' + i);
  }
});

test('cross widthController: 250 seeded random scenarios match www JS trace and snapshots', () => {
  const rand = makeRng(0x5eed1234);
  const initialPool = [
    null,
    { mode: 'auto' },
    { mode: 'auto', originalWidth: 90 },
    { mode: 'auto', originalWidth: 120 },
    { mode: 'off', originalWidth: null },
    { mode: 'off', originalWidth: 110 },
  ];
  const payloads = [
    { screen_width: 0 }, { screen_width: 40 }, { screen_width: 80 }, { screen_width: 100 }, { screen_width: 150 },
    { autocorrect: 0 }, { screen_width: [0, 40] }, { screen_width: -1 }, { screen_width: 80.5 }, null, 'tekst',
  ];
  const actions = ['status', 'auto', 'reset', 'bogus'];
  const scenarios = [];
  for (let s = 0; s < 250; s++) {
    const initial = structuredClone(initialPool[Math.floor(rand() * initialPool.length)]);
    const steps = [{ kind: 'start' }];
    const len = 25 + Math.floor(rand() * 15);
    for (let i = 1; i < len; i++) {
      const r = rand();
      if (r < 0.38) steps.push({ kind: 'emit', payload: structuredClone(payloads[Math.floor(rand() * payloads.length)]) });
      else if (r < 0.68) steps.push({ kind: 'advance', ms: [500, 1500, 2000, 2001, 3000][Math.floor(rand() * 5)] });
      else if (r < 0.94) steps.push({ kind: 'command', action: actions[Math.floor(rand() * actions.length)] });
      else if (i === len - 2) steps.push({ kind: 'destroy' });
      else steps.push({ kind: 'start' });
    }
    steps.push({ kind: 'advance', ms: 10000 });
    scenarios.push({ initial, steps });
  }
  const luaOut = runDriverLua(scenarios);
  for (let i = 0; i < scenarios.length; i++) {
    const jsOut = runScenarioJs(scenarios[i]);
    assert.deepEqual(luaOut[i], jsOut, 'random scenario mismatch at seed index ' + i);
  }
});
