// Commit message guard: ASCII printable characters plus LF, first line <= 100 chars,
// no banned whole words, no wave/run codes, no commit-id references, no camelCase,
// no fixup/squash markers. Zero external dependencies (Node 24).
import { readFileSync, existsSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MAX_FIRST_LINE = 100;
const BANNED_WORDS = [
  'fala', 'red', 'green', 'hunt', 'lustro', 'interop', 'mirror', 'e2e',
  'dg', 'www', 'harness', 'spec',
];

const PATTERNS = BANNED_WORDS.map((word) => [
  new RegExp(`\\b${word}\\b`, 'i'),
  `banned word '${word}'`,
]).concat([
  [/\brun\s+\d{4,}\b/i, 'run number reference'],
  [/\bW\d{1,3}\b/, 'wave code W..'],
  [/\bM\d{1,3}\b/, 'wave code M..'],
  [/\bB\d{1,3}\b/, 'wave code B..'],
  [/\b\d[A-Z]-[A-Z]\d\b/, 'code pattern like 7K-B1'],
  [/\b\d[A-Z]\/[A-Z]\d\b/, 'code pattern like 7J/A3'],
  [/@\s*[0-9a-f]{7,}\b/i, 'commit id after @'],
  [/[a-z][A-Z]/, 'camelCase'],
  [/\bfixup\b|\bsquash\b/i, 'fixup/squash marker'],
]);

export function validateCommitMsg(message) {
  const errors = [];
  if (typeof message !== 'string' || message.trim().length === 0) {
    return ['empty message'];
  }
  const first = message.split('\n')[0];
  if (first.length > MAX_FIRST_LINE) {
    errors.push(`first line too long: ${first.length} > ${MAX_FIRST_LINE}`);
  }
  for (let i = 0; i < message.length; i++) {
    const code = message.charCodeAt(i);
    if ((code < 32 && message[i] !== '\n') || code > 126) {
      errors.push('non-ascii or disallowed control character');
      break;
    }
  }
  for (const [rx, label] of PATTERNS) {
    if (rx.test(message)) errors.push(`forbidden pattern: ${label}`);
  }
  return errors;
}

function readMessageFromArgs(args) {
  if (args.length === 1 && args[0] === '--env') {
    return process.env.COMMIT_MSG || '';
  }
  const arg = args[0];
  if (!arg) return null;
  if (arg === '-') return readFileSync(0, 'utf8');
  if (existsSync(arg) && statSync(arg).isFile()) return readFileSync(arg, 'utf8');
  return args.join(' ');
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const message = readMessageFromArgs(process.argv.slice(2));
  if (message === null) {
    console.error('usage: node scripts/check_commit_msg.mjs [--env | - | file | message...]');
    process.exit(2);
  }
  const problems = validateCommitMsg(message);
  if (problems.length > 0) {
    for (const p of problems) console.error(`lint: ${p}`);
    process.exit(1);
  }
}
