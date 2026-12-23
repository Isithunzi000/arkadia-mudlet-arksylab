import { engine, codec as defaultCodec, profile as defaultProfile, tables as defaultTables } from './engine.js';

// Czysta decyzja odbioru dla jednej kompletnej linii tekstu (bez ANSI).
// Zwraca { action: 'pass' } albo { action: 'replace', start, end, replacement, ... },
// gdzie replacement jest tekstem do wstawienia na [start, end) w lineText.
// Modul nigdy nie dotyka DOM ani Output, a content pozostaje surowym stringiem
// (escape HTML wykonuje wylacznie warstwa wypisu w shimie).
export function decideSpeechLine(rawText, deps) {
  try {
    if (typeof rawText !== 'string' || !rawText) return { action: 'pass' };
    const lineText = rawText.replace(/[\r\n]/g, '');
    if (!lineText) return { action: 'pass' };

    const p = deps.profile ?? defaultProfile;
    const codec = deps.codec ?? defaultCodec;
    const proc = deps.processLineFn ?? ((t, o) => codec.processLine(t, o));
    const res = proc(lineText, { key: deps.getKey(), defaultDialectId: deps.getDialectId() });
    if (!res || res.matched !== true || typeof res.line !== 'string' || typeof res.content !== 'string') {
      return { action: 'pass' };
    }
    if (res.mode !== 'open' && res.mode !== 'keyed') return { action: 'pass' };

    const m = engine.matchSpeakingLine(lineText);
    if (!m) return { action: 'pass' };
    const start = lineText.length - m.payload.length;
    if (start < 0 || start > lineText.length) return { action: 'pass' };

    const marker = engine.buildSpeechMarker(p, res.mode, res.dialectId, codec.tables ?? defaultTables);
    const prefixText = lineText.slice(0, start);
    const expectedFull = `${prefixText}${marker} ${res.content}`;
    if (res.line !== expectedFull || lineText.slice(start) !== m.payload) return { action: 'pass' };

    const replacement = `${marker} ${res.content}`;
    const end = lineText.length;
    if (lineText.slice(0, start) + replacement !== res.line) return { action: 'pass' };

    const colors = deps.getColors();
    const colorHex = res.mode === 'keyed' ? colors.keyed : colors.open;

    const verdict = {
      action: 'replace',
      start,
      end,
      replacement,
      prefixText,
      marker,
      content: res.content,
      lineText,
      colorHex,
      mode: res.mode,
    };
    if (typeof deps.getEcho === 'function' && deps.getEcho() === true) verdict.alsoRaw = true;
    return verdict;
  } catch {
    return { action: 'pass' };
  }
}
