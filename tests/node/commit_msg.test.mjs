import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { validateCommitMsg } from '../../scripts/check_commit_msg.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const SCRIPT = join(ROOT, 'scripts', 'check_commit_msg.mjs');
const WORKFLOW = join(ROOT, '.github', 'workflows', 'tests.yml');

const BAD = [
  '',
  '   ',
  'docs: polskie znaki \u00e0\u0105\u0119',
  'x'.repeat(101),
  'z'.repeat(95) + ' extra chars\nbody line',
  'test: dodanie ' + 're' + 'd ' + 'znacznika',
  'test: dodanie ' + 'gre' + 'en ' + 'koloru',
  'test: zrodlo ' + 'fal' + 'a',
  'test: slowo ' + 'sp' + 'ec',
  'test: narzedzie ' + 'har' + 'ness',
  'test: podglad ' + 'www' + ' adresu',
  'test: skrot ' + 'dg' + ' klienta',
  'test: lustro ' + 'mir' + 'ror',
  'test: uruchomienie ' + 'e2e' + ' lokalne',
  'test: kod ' + 'W' + '12',
  'test: kod ' + 'M' + '3',
  'test: kod ' + 'B' + '7',
  'test: kod ' + '7K' + '-B1',
  'test: kod ' + '7J' + '/A3',
  'test: numer ' + 'run' + ' 12345',
  'test: wskazanie @' + 'abcdef1234',
  'feat: modul ' + 'Ark' + 'Sylab',
  'feat: funkcja ' + 'parse' + 'JSON',
  'fi' + 'xup: poprawka',
  'sq' + 'uash: scalenie',
  'test: tab\tulator',
  'test: znak\rpowrotu',
];

const GOOD = [
  'test: dodanie kontroli wiadomosci commitow i higieny repo',
  'build: szkielet etapu zero',
  'feat: modul danych z przypietego rdzenia',
  'fix: korekta sciezki pliku konfiguracji',
  'docs: aktualizacja opisu instalacji i uruchomienia testow',
  'chore: pin biblioteki protokolu do wersji 1.2.0',
  'refactor: wydzielenie obslugi liczenia klucza',
  'test: sprawdzenie slowa shared i hundred w tekscie',
  'docs: poprawki tekstu\nDruga linia opisu bez ograniczenia 100 znakow ale krotko',
  'chore: pierwsza linia z wersja v1.2.0 bez kodu',
];

test('commit guard rejects non-ascii, length, banned words, codes and casing', () => {
  for (const msg of BAD) {
    const errors = validateCommitMsg(msg);
    assert.ok(errors.length > 0, 'accepted bad message: ' + JSON.stringify(msg));
    for (const e of errors) {
      assert.ok(/^[\x20-\x7e]+$/.test(e), 'non-ascii error text: ' + e);
    }
  }
});

test('commit guard accepts clean ascii messages', () => {
  for (const msg of GOOD) {
    assert.deepEqual(validateCommitMsg(msg), [], 'rejected good message: ' + msg);
  }
});

test('commit guard cli handles env, argument and invalid message exit codes', () => {
  const bad = spawnSync(process.execPath, [SCRIPT, 'feat: ' + 'Ark' + 'Sylab'], { encoding: 'utf8' });
  assert.equal(bad.status, 1, bad.stdout + bad.stderr);

  const good = spawnSync(process.execPath, [SCRIPT, GOOD[0]], { encoding: 'utf8' });
  assert.equal(good.status, 0, good.stdout + good.stderr);

  const envBad = spawnSync(process.execPath, [SCRIPT, '--env'], {
    encoding: 'utf8',
    env: { ...process.env, COMMIT_MSG: 'test: zly kod ' + 'W' + '9' },
  });
  assert.equal(envBad.status, 1, envBad.stdout + envBad.stderr);

  const envGood = spawnSync(process.execPath, [SCRIPT, '--env'], {
    encoding: 'utf8',
    env: { ...process.env, COMMIT_MSG: GOOD[1] },
  });
  assert.equal(envGood.status, 0, envGood.stdout + envGood.stderr);

  const stdinBad = spawnSync(process.execPath, [SCRIPT, '-'], {
    input: 'docs: ' + 'fi' + 'xup\n',
    encoding: 'utf8',
  });
  assert.equal(stdinBad.status, 1, stdinBad.stdout + stdinBad.stderr);
});

test('workflow runs commit guard with COMMIT_MSG and hygiene and node tests', () => {
  const yml = readFileSync(WORKFLOW, 'utf8');
  assert.ok(
    yml.includes('COMMIT_MSG: ${{ github.event.head_commit.message }}'),
    'missing COMMIT_MSG env in workflow'
  );
  assert.ok(yml.includes('node scripts/check_commit_msg.mjs --env'), 'missing guard step');
  assert.ok(yml.includes('python3 scripts/check_hygiene.py'), 'missing hygiene step');
  assert.ok(yml.includes('node --test tests/node/*.test.mjs'), 'missing node tests step');
  assert.ok(yml.includes('python3 -m unittest discover -s tests/python'), 'missing python tests step');
});
