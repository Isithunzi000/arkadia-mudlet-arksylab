import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildGolden } from '../../vendor_cache/arksylab-js/scripts/generate_vectors.mjs';
import { spawnSync } from 'node:child_process';
import { writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { createCodec } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/index.js';
import { deriveKey } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/crypto.js';
import { loadDefaultDialects } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/syllables.js';
import { arkadiaProfile } from '../../vendor_cache/arksylab-js/packages/arksylab-js/src/profile/arkadia.js';
import { buildModel, renderLua } from '../../scripts/gen_from_pin.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

test('committed golden.json is in sync with the pinned generator and library vector file', async () => {
  const fresh = buildGolden();
  const committed = JSON.parse(readFileSync(join(ROOT, 'tests', 'vectors', 'golden.json'), 'utf8'));
  const libraryCopy = JSON.parse(readFileSync(join(ROOT, 'vendor_cache', 'arksylab-js', 'vectors', 'golden.json'), 'utf8'));
  assert.deepEqual(fresh, committed);
  assert.deepEqual(fresh, libraryCopy);
});

test('gen_data.lua is byte-identical with renderLua of the pinned library model', async () => {
  const model = await buildModel(join(ROOT, 'vendor_cache', 'arksylab-js'), ROOT);
  const expectedLua = renderLua(model);
  const committedLua = readFileSync(join(ROOT, 'src', 'arksylab', 'gen_data.lua'), 'utf8');
  assert.equal(committedLua, expectedLua);
});

test('cross JS vs Lua: createCodec().decodePayload agrees on all 98 golden vectors', () => {
  const golden = JSON.parse(readFileSync(join(ROOT, 'tests', 'vectors', 'golden.json'), 'utf8'));
  const key = deriveKey(golden.passphrase);
  const codec = createCodec({ tables: loadDefaultDialects(), profile: arkadiaProfile });
  const luaBin = process.env.LUA_BIN || join(ROOT, 'build', 'lua515', process.platform === 'win32' ? 'lua.exe' : 'lua');
  const dir = mkdtempSync(join(tmpdir(), 'arksylab-golden-cross-'));
  try {
    const inPath = join(dir, 'in.txt');
    const outPath = join(dir, 'out.txt');
    const hex = (s) => Buffer.from(s, 'utf8').toString('hex');
    const lines = golden.vectors.map((v) => `codecDecode|${hex(v.wire)}|${v.mode === 'keyed' ? Buffer.from(key).toString('hex') : ''}`);
    writeFileSync(inPath, lines.join('\n') + '\n', 'ascii');
    const res = spawnSync(luaBin, [join(ROOT, 'tests', 'lua', 'cross_core_driver.lua'), ROOT, inPath, outPath], {
      cwd: ROOT, encoding: 'utf8', timeout: 60000,
    });
    assert.equal(res.status, 0, res.stderr);
    const out = readFileSync(outPath, 'utf8').split('\n').filter(Boolean);
    assert.equal(out.length, golden.vectors.length);
    golden.vectors.forEach((v, i) => {
      const exp = codec.decodePayload(v.wire, { key: v.mode === 'keyed' ? key : null });
      const got = out[i] === 'NIL' ? null : JSON.parse(Buffer.from(out[i], 'hex').toString('utf8'));
      assert.deepEqual(got, exp, `decodePayload mismatch on ${v.dialect}/${v.mode}/${v.label}`);
    });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
