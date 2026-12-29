import { act, createElement } from 'react';
import type { Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { RESUMED_NOTICE, shiftEndedNotice } from './shiftRules';

/** The hook with a fake server, and a component that draws nothing. */
const api = vi.hoisted(() => ({ syncShift: vi.fn(), updateShift: vi.fn(), sendLocation: vi.fn() }));
vi.mock('./recyclerApi', () => api);
const gps = vi.hoisted(() => ({ getPosition: vi.fn() }));
vi.mock('./position', () => gps);
vi.mock('./offerAlert', () => ({ enableOfferAlert: vi.fn() }));
/** Web by default; the Android app is the last group of tests. */
const platform = vi.hoisted(() => ({ native: false }));
vi.mock('../lib/platform', () => ({
  get isNativeApp() {
    return platform.native;
  },
}));
const background = vi.hoisted(() => ({ shareInBackground: vi.fn(), stop: vi.fn() }));
vi.mock('./sharing', () => background);

type Shift = ReturnType<typeof import('./useShift').useShift>;
let shift: Shift;
let root: Root | null = null;
let stored: Map<string, string>;
/** Listeners of the fake window and document, by event name. */
let listeners: Map<string, Set<() => void>>;
let page: { nodeType: number; activeElement: null; visibilityState: string } & Listening;
let useShift: typeof import('./useShift').useShift;
let createRoot: typeof import('react-dom/client').createRoot;

interface Listening {
  addEventListener: (name: string, listener: () => void) => void;
  removeEventListener: (name: string, listener: () => void) => void;
}

const listening: Listening = {
  addEventListener: (name, listener) => {
    listeners.set(name, (listeners.get(name) ?? new Set()).add(listener));
  },
  removeEventListener: (name, listener) => void listeners.get(name)?.delete(listener),
};

const fire = (name: string) => act(async () => listeners.get(name)?.forEach((run) => run()));
const pass = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms));

/** Opens the recycler screen, as after signing in, reloading or reopening. */
async function open(profileOnShift: boolean) {
  function Probe() {
    shift = useShift('user-1', profileOnShift);
    return null;
  }
  const container = { nodeType: 1, tagName: 'DIV', ownerDocument: page, ...listening };
  root = createRoot(container as unknown as Element);
  await act(async () => root!.render(createElement(Probe)));
}

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.clearAllMocks();
  platform.native = false;
  background.shareInBackground.mockReturnValue(background.stop);
  stored = new Map();
  listeners = new Map();
  // There is no DOM library here: just enough for React to run effects.
  class HTMLIFrameElement {}
  page = { nodeType: 9, activeElement: null, visibilityState: 'visible', ...listening };
  vi.stubGlobal(
    'window',
    Object.assign(globalThis, { HTMLIFrameElement, document: page, ...listening }),
  );
  vi.stubGlobal('document', page);
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => void stored.set(key, value),
    removeItem: (key: string) => void stored.delete(key),
  });
  api.syncShift.mockResolvedValue('off');
  api.updateShift.mockResolvedValue(null);
  api.sendLocation.mockResolvedValue(true);
  gps.getPosition.mockResolvedValue({ latitude: 0, longitude: 0 });
  ({ createRoot } = await import('react-dom/client'));
  ({ useShift } = await import('./useShift'));
});
afterEach(async () => {
  await act(async () => root?.unmount());
  root = null;
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const notice = () => shift.shiftChange;

describe('reopening with a saved session (reload, closed or killed app)', () => {
  it('shows the shift as on only after the server confirms it, with a notice', async () => {
    let answer!: (state: string) => void;
    api.syncShift.mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
    await open(true);
    expect(shift).toMatchObject({ onShift: false, checking: true });
    expect(api.sendLocation).not.toHaveBeenCalled();

    await act(async () => answer('on'));
    expect(shift).toMatchObject({ onShift: true, checking: false });
    expect(notice()).toEqual(RESUMED_NOTICE);
    expect(api.syncShift).toHaveBeenCalledWith(true);
    expect(api.sendLocation).toHaveBeenCalledOnce();
  });

  it('turns off and says so when the last location is too old', async () => {
    api.syncShift.mockResolvedValue('closed_stale');
    await open(true);
    expect(shift.onShift).toBe(false);
    expect(notice()).toEqual(shiftEndedNotice('closed_stale'));
    expect(api.sendLocation).not.toHaveBeenCalled();
  });

  it('says so when the server ended the shift while the app was closed', async () => {
    stored.set('biogrid.shiftOn', 'user-1');
    await open(false);
    expect(notice()).toEqual(shiftEndedNotice('off'));
    expect(stored.size).toBe(0);
  });

  it('says nothing to someone who was not on shift', async () => {
    stored.set('biogrid.shiftOn', 'someone-else');
    await open(false);
    expect(shift).toMatchObject({ onShift: false, checking: false });
    expect(notice()).toBeNull();
  });

  it('keeps checking without internet and asks again', async () => {
    api.syncShift.mockResolvedValueOnce(null).mockResolvedValue('on');
    await open(true);
    expect(shift).toMatchObject({ onShift: false, checking: true });
    await fire('online');
    expect(shift.onShift).toBe(true);
    expect(api.syncShift).toHaveBeenLastCalledWith(true);
  });
});

describe('while the screen is open', () => {
  async function onShift() {
    api.syncShift.mockResolvedValue('on');
    await open(true);
    expect(stored.get('biogrid.shiftOn')).toBe('user-1');
  }

  async function expectEnded(state: 'off' | 'closed_stale' | 'other_device') {
    expect(shift.onShift).toBe(false);
    expect(notice()).toEqual(shiftEndedNotice(state));
    const sent = api.sendLocation.mock.calls.length;
    await pass(120_000);
    expect(api.sendLocation).toHaveBeenCalledTimes(sent);
    // Later answers of "off" keep the reason on screen.
    api.syncShift.mockResolvedValue('off');
    await pass(30_000);
    expect(notice()).toEqual(shiftEndedNotice(state));
  }

  it.each(['off', 'closed_stale', 'other_device'] as const)(
    'follows the server on the periodic check: %s',
    async (state) => {
      await onShift();
      api.syncShift.mockResolvedValue(state);
      await pass(30_000);
      expect(api.syncShift).toHaveBeenLastCalledWith(false);
      await expectEnded(state);
    },
  );

  it('asks again when it comes back to the foreground', async () => {
    await onShift();
    api.syncShift.mockResolvedValue('closed_stale');
    page.visibilityState = 'hidden';
    await fire('visibilitychange');
    expect(shift.onShift).toBe(true);
    page.visibilityState = 'visible';
    await fire('visibilitychange');
    expect(shift.onShift).toBe(false);
  });

  it('asks at once when the server refuses a location', async () => {
    await onShift();
    api.sendLocation.mockResolvedValue(false);
    api.syncShift.mockResolvedValue('other_device');
    await pass(60_000);
    expect(shift.onShift).toBe(false);
  });

  it.each(['denied', 'unavailable'] as const)(
    'sends nothing with location %s, so the server ends the shift',
    async (status) => {
      gps.getPosition.mockResolvedValue(status);
      await onShift();
      expect(shift.location).toBe(status);
      expect(api.sendLocation).not.toHaveBeenCalled();
      api.syncShift.mockResolvedValue('closed_stale');
      await pass(30_000);
      expect(shift.onShift).toBe(false);
    },
  );

  it('keeps the shift when the server cannot be reached', async () => {
    await onShift();
    api.syncShift.mockResolvedValue(null);
    await pass(60_000);
    expect(shift.onShift).toBe(true);
  });
});

describe('the switch', () => {
  it('turns on without the resumed notice, and remembers it', async () => {
    await open(false);
    api.syncShift.mockResolvedValue('on');
    await act(() => shift.changeShift(true));
    await pass(30_000);
    expect(shift.onShift).toBe(true);
    expect(notice()).toBeNull();
    expect(stored.get('biogrid.shiftOn')).toBe('user-1');
  });

  it('clears the notice and forgets the shift when turned off', async () => {
    api.syncShift.mockResolvedValue('on');
    await open(true);
    await act(() => shift.changeShift(false));
    expect(shift.onShift).toBe(false);
    expect(notice()).toBeNull();
    expect(stored.size).toBe(0);
  });

  it('ignores an answer asked for before the tap', async () => {
    let answer!: (state: string) => void;
    await open(false);
    api.syncShift.mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
    await pass(30_000);
    await act(() => shift.changeShift(true));
    await act(async () => answer('off'));
    expect(shift.onShift).toBe(true);
    expect(notice()).toBeNull();
  });
});

describe('in the Android app', () => {
  type Handlers = Parameters<typeof import('./sharing').shareInBackground>[0];
  const handlers = () => background.shareInBackground.mock.lastCall![0] as Handlers;

  beforeEach(() => {
    platform.native = true;
  });

  it('shares in the background only while on shift, without the web reports', async () => {
    await open(false);
    expect(background.shareInBackground).not.toHaveBeenCalled();
    await act(() => shift.changeShift(true));
    expect(background.shareInBackground).toHaveBeenCalledOnce();
    await pass(120_000);
    expect(gps.getPosition).not.toHaveBeenCalled();
  });

  it('sends for the signed-in recycler and shows the status', async () => {
    const onFailure = vi.fn();
    await open(false);
    await act(() => shift.changeShift(true));
    await act(async () => void (await handlers().send({ latitude: 0, longitude: 0 }, onFailure)));
    expect(api.sendLocation).toHaveBeenCalledWith(
      'user-1',
      { latitude: 0, longitude: 0 },
      onFailure,
    );
    await act(async () => handlers().report('foreground_only'));
    expect(shift.location).toBe('foreground_only');
  });

  it('stops when the shift is turned off', async () => {
    await open(false);
    await act(() => shift.changeShift(true));
    expect(background.stop).not.toHaveBeenCalled();
    await act(() => shift.changeShift(false));
    expect(background.stop).toHaveBeenCalledOnce();
  });

  it.each(['off', 'closed_stale', 'other_device'] as const)(
    'stops when the server says the shift is %s',
    async (state) => {
      api.syncShift.mockResolvedValue('on');
      await open(true);
      api.syncShift.mockResolvedValue(state);
      // What the heartbeat does in the background.
      await act(async () => handlers().check());
      expect(shift.onShift).toBe(false);
      expect(background.stop).toHaveBeenCalledOnce();
    },
  );

  it('keeps sharing when the shift-off does not reach the server', async () => {
    api.syncShift.mockResolvedValue('on');
    await open(true);
    api.updateShift.mockResolvedValue('No hay conexión.');
    await act(() => shift.changeShift(false));
    expect(shift.onShift).toBe(true);
    expect(background.stop).not.toHaveBeenCalled();
  });

  it('starts again on "Volver a intentar"', async () => {
    await open(false);
    await act(() => shift.changeShift(true));
    await act(async () => shift.retryLocation());
    expect(background.stop).toHaveBeenCalledOnce();
    expect(background.shareInBackground).toHaveBeenCalledTimes(2);
  });
});
