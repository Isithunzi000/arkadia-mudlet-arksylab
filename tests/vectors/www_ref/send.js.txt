import { engine, codec as defaultCodec, profile as defaultProfile } from './engine.js';

export const NO_CONTENT_MSG = 'Brak treści wiadomości — nic nie wysłano.';
export const TARGET_REFUSAL_MSG = 'Nie rozpoznano odbiorcy lub brak treści wiadomości — nic nie wysłano.';
const SEND_FAIL_MSG = 'Nie udało się wysłać zakodowanej wypowiedzi.';
const SEND_ERROR_MSG = 'Błąd wysyłki ArkSylab — nic nie wysłano.';

function translateOr(key, params, locale, fallback) {
  return engine.translate(key, params, locale) ?? fallback;
}

function unknownCarrierMessage(carrierToken, profile, locale) {
  return translateOr(
    'error.unknownCarrier',
    { token: carrierToken, valid: profile.carrierCommands.join(' ') },
    locale,
    'Nieznana komenda mowy.',
  );
}

// Pure adapter over the core 1.3.0 speech and target parser.
// Passive data only: objects list and the local RAM odmien cache callback.
export function decideSend(argsText, mode, deps) {
  const profile = deps.profile ?? defaultProfile;
  const codec = deps.codec ?? defaultCodec;
  const locale = profile.locale || 'pl';

  const frame = engine.parseSpeechFrame(profile, argsText);
  if (frame.mode === 'refuse') return { kind: 'refuse', message: NO_CONTENT_MSG };
  if (frame.mode === 'unknown_carrier') {
    return { kind: 'refuse', message: unknownCarrierMessage(frame.token, profile, locale) };
  }

  const carrier = frame.carrier;
  const adverb = frame.adverb !== '' ? frame.adverb : null;
  let recipient = null;
  let text = frame.text;

  if (frame.mode === 'target') {
    const picked = engine.pickTarget(
      frame.text,
      frame.preferCase,
      true,
      {
        getObjects: () => (typeof deps.getObjects === 'function' ? (deps.getObjects() || []) : []),
        getOdmianaForms: (key) => (typeof deps.getOdmianaForms === 'function' ? deps.getOdmianaForms(key) : undefined),
      },
      {},
    );
    if ('error' in picked) return { kind: 'refuse', message: TARGET_REFUSAL_MSG };
    recipient = frame.recipientPrefix + picked.target;
    text = picked.content;
  }

  if (recipient !== null && /[;#]/.test(recipient)) return { kind: 'refuse', message: TARGET_REFUSAL_MSG };
  if (adverb !== null && /[;#]/.test(adverb)) return { kind: 'refuse', message: NO_CONTENT_MSG };
  if (!text.trim()) return { kind: 'refuse', message: NO_CONTENT_MSG };

  const check = engine.checkSend({ profile, carrier, text, mode, hasPassphrase: deps.hasPassphrase() });
  if (!check.ok) {
    if (check.code === engine.SEND_ERRORS.UNKNOWN_CARRIER) {
      return { kind: 'refuse', message: unknownCarrierMessage(carrier, profile, locale) };
    }
    if (check.code === engine.SEND_ERRORS.KEYED_NEEDS_PASSPHRASE) {
      return {
        kind: 'refuse',
        message: translateOr('error.keyedNeedsPassphrase', {}, locale, 'Tryb haslowy wymaga hasla.'),
      };
    }
    if (check.code === engine.SEND_ERRORS.OVER_LIMIT) {
      return {
        kind: 'refuse',
        message: translateOr('error.overLimit', {
          mode: mode === 'open' ? 'jawny' : 'haslowy',
          max: check.max ?? 0,
          actual: check.actual ?? 0,
        }, locale, 'Za dluga tresc.'),
      };
    }
    return { kind: 'refuse', message: NO_CONTENT_MSG };
  }

  let wire;
  try {
    const key = mode === 'keyed' ? deps.getKey() : null;
    if (mode === 'keyed' && !key) {
      return {
        kind: 'refuse',
        message: translateOr('error.keyedNeedsPassphrase', {}, locale, 'Tryb haslowy wymaga hasla.'),
      };
    }
    const enc = codec.encodeForSend(text, { mode, dialectId: deps.getDialectId(), key });
    if (enc.wire.length > profile.maxWireChars) {
      return { kind: 'refuse', message: NO_CONTENT_MSG };
    }
    wire = enc.wire;
  } catch {
    return { kind: 'refuse', message: NO_CONTENT_MSG };
  }

  try {
    const full = engine.buildSendLine({ profile, mode, carrier, adverb, recipient, wire });
    const prefix = profile.sendPrefixes[mode];
    if (!full.startsWith(`${prefix} `)) {
      return { kind: 'refuse', message: NO_CONTENT_MSG };
    }
    const command = full.slice(prefix.length + 1);
    if (!command.startsWith(carrier)) return { kind: 'refuse', message: NO_CONTENT_MSG };
    return { kind: 'game', command, carrier, text, adverb, recipient, wire };
  } catch {
    return { kind: 'refuse', message: NO_CONTENT_MSG };
  }
}

// Zwraca true = komenda zjedzona przez wtyczke, false = przekaz do klienta.
export function createAsAshHandler(deps) {
  const safePrint = (text) => {
    try { deps.outputPrint(text); } catch { /* ignore */ }
  };
  return (command) => {
    const m = /^\s*(as|ash)(?:\s+([\s\S]*))?$/i.exec(typeof command === 'string' ? command : '');
    if (!m) return false;
    const mode = m[1].toLowerCase() === 'ash' ? 'keyed' : 'open';
    const argsText = (m[2] ?? '').trim();
    try {
      const decision = decideSend(argsText, mode, deps);
      if (decision.kind === 'refuse') {
        safePrint(decision.message);
        return true;
      }
      try {
        const r = deps.sendQuiet(decision.command);
        if (r === false) {
          safePrint(SEND_FAIL_MSG);
        } else if (r && typeof r.then === 'function') {
          Promise.resolve(r).catch(() => safePrint(SEND_FAIL_MSG));
        }
      } catch {
        safePrint(SEND_FAIL_MSG);
      }
      return true;
    } catch {
      safePrint(SEND_ERROR_MSG);
      return true;
    }
  };
}
