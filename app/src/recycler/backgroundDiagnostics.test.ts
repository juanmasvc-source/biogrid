import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  countEvent,
  countSkipped,
  countUpload,
  failureCode,
  readDiagnostics,
  resetDiagnostics,
  watchHidden,
} from './backgroundDiagnostics';

const page = { visibilityState: 'visible' };
let onChange: () => void;
let stopWatching: () => void;
const show = (state: 'visible' | 'hidden') => {
  page.visibilityState = state;
  onChange();
};

beforeEach(() => {
  vi.useFakeTimers();
  page.visibilityState = 'visible';
  vi.stubGlobal('window', globalThis);
  vi.stubGlobal(
    'document',
    Object.assign(page, {
      addEventListener: (_: string, run: () => void) => (onChange = run),
      removeEventListener: vi.fn(),
    }),
  );
  resetDiagnostics();
  stopWatching = watchHidden();
});
afterEach(() => {
  stopWatching();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('with the app on screen', () => {
  it('counts nothing', () => {
    countEvent('beat', Date.now(), false);
    countEvent('plugin', Date.now());
    countSkipped('skippedBusy');
    countUpload()(true);
    vi.advanceTimersByTime(60_000);
    const { clock, beat, plugin, skippedBusy, started, succeeded } = readDiagnostics();
    for (const counter of [clock, beat, plugin, skippedBusy, started, succeeded]) {
      expect(counter).toEqual({ count: 0, lastAt: null });
    }
  });
});

describe('with the app hidden', () => {
  beforeEach(() => show('hidden'));

  it('counts events and the clock of the page, with the time of the last', () => {
    vi.advanceTimersByTime(30_000);
    countEvent('beat', Date.now(), true);
    countEvent('plugin', Date.now());
    const { beat, plugin, clock } = readDiagnostics();
    expect(beat).toEqual({ count: 1, lastAt: Date.now() });
    expect(plugin.count).toBe(1);
    expect(clock.count).toBe(6);
  });

  it('tells held back events apart when they arrive on return', () => {
    const produced = Date.now() + 1_000;
    vi.advanceTimersByTime(300_000);
    show('visible');
    vi.advanceTimersByTime(1_000);
    countEvent('beat', produced, true);
    countEvent('plugin', produced);
    countEvent('plugin', Date.now());
    const { beat, beatLate, plugin, pluginLate } = readDiagnostics();
    expect([beat.count, beatLate.count]).toEqual([0, 1]);
    expect([plugin.count, pluginLate.count]).toEqual([0, 1]);
  });

  it('counts uploads by result, also when the answer comes on return', () => {
    countUpload()(true);
    const finish = countUpload();
    vi.advanceTimersByTime(40_000);
    show('visible');
    finish(false, { status: 401, code: 'PGRST301', message: 'secret' });
    const js = readDiagnostics();
    expect([js.started.count, js.succeeded.count, js.failed.count]).toEqual([2, 1, 1]);
    expect(js.codes).toEqual({ 'HTTP 401 PGRST301': 1 });
    expect(js.slowestMs).toBe(40_000);
  });

  it('starts again from zero, ignoring an upload from before', () => {
    const finish = countUpload();
    resetDiagnostics();
    finish(true);
    const { started, succeeded } = readDiagnostics();
    expect([started.count, succeeded.count]).toEqual([0, 0]);
  });
});

describe('failureCode', () => {
  it('names connection problems', () => {
    expect(failureCode({ status: 0, message: 'AbortError: too long' })).toBe('TIEMPO_AGOTADO');
    expect(failureCode({ status: 0, message: 'TypeError: Failed to fetch' })).toBe('SIN_RED');
    expect(failureCode()).toBe('DESCONOCIDO');
  });

  it('never repeats the message or an unexpected code', () => {
    expect(failureCode({ status: 403, code: '42501', message: 'POINT(1 2)' })).toBe(
      'HTTP 403 42501',
    );
    expect(failureCode({ status: 400, code: 'POINT(1 2)' })).toBe('HTTP 400');
  });
});
