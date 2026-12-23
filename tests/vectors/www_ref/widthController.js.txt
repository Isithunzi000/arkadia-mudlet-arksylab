import { engine, profile as defaultProfile } from './engine.js';
import { STORAGE_KEYS } from './state.js';

const DEFAULT_READ_TIMEOUT_MS = 2000;
const DEFAULT_SET_TIMEOUT_MS = 2000;

function defaultClock() {
  return {
    setTimeout: (fn, ms) => globalThis.setTimeout(fn, ms),
    clearTimeout: (id) => globalThis.clearTimeout(id),
  };
}

export function createWidthController(deps) {
  const profile = deps.profile ?? defaultProfile;
  const clock = deps.clock ?? defaultClock();
  const readMs = deps.readTimeoutMs ?? DEFAULT_READ_TIMEOUT_MS;
  const setMs = deps.setTimeoutMs ?? DEFAULT_SET_TIMEOUT_MS;
  const store = deps.store;

  const stored = store.get(STORAGE_KEYS.width, undefined);
  let state = engine.createWidthState(profile, stored ?? {});
  let readTimer = null;
  let setTimer = null;
  let started = false;
  let destroyed = false;
  let unsubscribe = null;

  function clearTimers() {
    if (readTimer !== null) {
      clock.clearTimeout(readTimer);
      readTimer = null;
    }
    if (setTimer !== null) {
      clock.clearTimeout(setTimer);
      setTimer = null;
    }
  }

  function syncTimers() {
    if (destroyed) {
      clearTimers();
      return;
    }
    if (state.pendingRead) {
      if (readTimer === null) {
        readTimer = clock.setTimeout(() => {
          readTimer = null;
          if (!destroyed && state.pendingRead) applyEvent({ type: 'read-timeout' });
        }, readMs);
      }
    } else if (readTimer !== null) {
      clock.clearTimeout(readTimer);
      readTimer = null;
    }

    if (state.pendingInternal !== null) {
      if (setTimer === null) {
        setTimer = clock.setTimeout(() => {
          setTimer = null;
          if (!destroyed && state.pendingInternal !== null) applyEvent({ type: 'set-timeout' });
        }, setMs);
      }
    } else if (setTimer !== null) {
      clock.clearTimeout(setTimer);
      setTimer = null;
    }
  }

  function executeEffect(effect) {
    if (effect.type === 'persist') {
      store.set(STORAGE_KEYS.width, { mode: effect.mode ?? 'auto', originalWidth: effect.originalWidth ?? null });
      return;
    }
    if (effect.type === 'send-command') {
      if (typeof effect.command === 'string' && effect.command) {
        try { deps.sendQuiet(effect.command); } catch { /* ignore */ }
      }
      return;
    }
    if (effect.type === 'gmcp-request') {
      try { deps.requestGmcp(effect.package ?? profile.widthControl?.request ?? 'char.options'); } catch { /* ignore */ }
      return;
    }
    if (effect.type === 'notify') {
      const text = engine.renderWidthNotice(effect);
      if (typeof text === 'string' && text) {
        for (const line of text.split('\n')) deps.outputPrint(line);
      }
    }
  }

  function applyEvent(event) {
    if (destroyed) return;
    const out = engine.reduceWidth(state, event);
    state = out.state;
    for (const effect of out.effects) executeEffect(effect);
    syncTimers();
  }

  const onGmcpOptions = (payload) => {
    if (destroyed) return;
    applyEvent({
      type: 'gmcp',
      package: profile.widthControl?.gmcpPackage ?? 'char.options',
      payload,
    });
  };

  return {
    start() {
      if (started || destroyed) return;
      started = true;
      if (typeof deps.subscribeGmcpOptions === 'function') {
        const u = deps.subscribeGmcpOptions(onGmcpOptions);
        if (typeof u === 'function') unsubscribe = u;
      }
      applyEvent({ type: 'start' });
    },
    command(action) {
      if (destroyed) return;
      applyEvent({ type: 'command', action });
    },
    getState() {
      return state;
    },
    destroy() {
      if (destroyed) return;
      destroyed = true;
      clearTimers();
      if (unsubscribe) {
        try { unsubscribe(); } catch { /* ignore */ }
        unsubscribe = null;
      }
    },
  };
}
