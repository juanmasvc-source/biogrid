import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/** The two native plugins, faked. What they do on a phone is not covered here. */
const native = vi.hoisted(() => {
  const state = {
    beat: null as null | ((beat: object) => void),
    moved: null as null | ((location?: object, error?: Error) => void),
  };
  const geolocation = { addWatcher: vi.fn(), removeWatcher: vi.fn() };
  const heartbeat = { prepare: vi.fn(), start: vi.fn(), stop: vi.fn(), addListener: vi.fn() };
  const removeListener = vi.fn();
  return { state, geolocation, heartbeat, removeListener };
});
vi.mock('@capacitor/core', () => ({
  registerPlugin: (name: string) =>
    name === 'ShiftHeartbeat' ? native.heartbeat : native.geolocation,
}));
const gps = vi.hoisted(() => ({ getPosition: vi.fn() }));
vi.mock('./position', () => gps);

type Sharing = typeof import('./backgroundSharing');
let sharing: Sharing;
let stored: Map<string, string>;
let page: { visibilityState: string };
let onVisibility: Set<() => void>;
const handlers = { send: vi.fn(), report: vi.fn(), check: vi.fn() };

const HERE = { latitude: 0, longitude: 0 };
const pass = (ms: number) => vi.advanceTimersByTimeAsync(ms);
const beat = async (data: object = HERE) => {
  native.state.beat?.(data);
  await pass(0);
};
const moved = async () => {
  native.state.moved?.(HERE);
  await pass(0);
};
async function start() {
  sharing.startBackgroundSharing(handlers);
  await pass(0);
}
async function stop() {
  sharing.stopBackgroundSharing();
  await pass(0);
}

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.resetAllMocks();
  native.state.beat = null;
  native.state.moved = null;
  stored = new Map();
  onVisibility = new Set();
  page = { visibilityState: 'visible' };
  vi.stubGlobal('window', globalThis);
  vi.stubGlobal(
    'document',
    Object.assign(page, {
      addEventListener: (_: string, run: () => void) => void onVisibility.add(run),
      removeEventListener: (_: string, run: () => void) => void onVisibility.delete(run),
    }),
  );
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => void stored.set(key, value),
    removeItem: (key: string) => void stored.delete(key),
  });
  native.heartbeat.prepare.mockResolvedValue({ location: true, notifications: true });
  native.heartbeat.stop.mockResolvedValue({ wasRunning: false });
  native.heartbeat.addListener.mockImplementation(async (_, listener) => {
    native.state.beat = listener;
    return { remove: native.removeListener };
  });
  native.geolocation.addWatcher.mockImplementation(async (_, callback) => {
    native.state.moved = callback;
    return 'watcher-1';
  });
  handlers.send.mockResolvedValue(true);
  gps.getPosition.mockResolvedValue(HERE);
  sharing = await import('./backgroundSharing');
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('starting', () => {
  it('shows a notification in Spanish and starts the 30-second heartbeat', async () => {
    await start();
    expect(native.geolocation.addWatcher.mock.calls[0][0]).toMatchObject({
      backgroundTitle: 'BioGrid: turno activo',
      backgroundMessage: 'Compartiendo tu ubicación. Apaga el turno para detenerla.',
      requestPermissions: false,
    });
    expect(native.heartbeat.start).toHaveBeenCalledWith({ intervalMs: 30_000 });
    expect(stored.get('biogrid.locationWatcher')).toBe('watcher-1');
  });

  it('shares nothing and shows no notification without precise location', async () => {
    native.heartbeat.prepare.mockResolvedValue({ location: false, notifications: true });
    await start();
    expect(handlers.report).toHaveBeenCalledWith('denied');
    expect(native.geolocation.addWatcher).not.toHaveBeenCalled();
    expect(native.heartbeat.start).not.toHaveBeenCalled();
    expect(handlers.send).not.toHaveBeenCalled();
  });

  it('reports a plugin that fails', async () => {
    native.geolocation.addWatcher.mockRejectedValue(new Error('no plugin'));
    await start();
    expect(handlers.report).toHaveBeenCalledWith('unavailable');
  });
});

describe('while sharing', () => {
  beforeEach(start);

  it('reports a phone lying still on every heartbeat', async () => {
    await beat();
    expect(handlers.send).toHaveBeenCalledWith(HERE, expect.any(Function));
    expect(handlers.report).toHaveBeenLastCalledWith('shared');
    for (let n = 2; n <= 5; n += 1) {
      await pass(30_000);
      await beat();
      expect(handlers.send).toHaveBeenCalledTimes(n);
    }
  });

  it('uploads once when both sources report close together', async () => {
    await beat();
    await moved();
    await pass(20_000);
    await moved();
    expect(handlers.send).toHaveBeenCalledOnce();
    await pass(5_000);
    await moved();
    expect(handlers.send).toHaveBeenCalledTimes(2);
  });

  it('never leaves 60 seconds between uploads, whatever moves in between', async () => {
    const sentAt: number[] = [];
    handlers.send.mockImplementation(async () => {
      sentAt.push(Date.now());
      return true;
    });
    for (let second = 0; second < 600; second += 1) {
      if (second % 30 === 0) await beat();
      // Updates from movement, stopping and starting at odd moments.
      if (second % 97 < 40 && second % 7 === 0) await moved();
      await pass(1_000);
    }
    const gaps = sentAt.slice(1).map((at, i) => at - sentAt[i]);
    expect(Math.max(...gaps)).toBeLessThanOrEqual(60_000);
  });

  it('does not send a second upload while one is in flight', async () => {
    handlers.send.mockReturnValue(new Promise(() => {}));
    await beat();
    await pass(30_000);
    await beat();
    expect(handlers.send).toHaveBeenCalledOnce();
  });

  it('asks the server when an upload is refused, and tries again later', async () => {
    handlers.send.mockResolvedValueOnce(false);
    await beat();
    expect(handlers.report).toHaveBeenLastCalledWith('send_failed');
    expect(handlers.check).toHaveBeenCalledOnce();
    await pass(30_000);
    await beat();
    expect(handlers.report).toHaveBeenLastCalledWith('shared');
  });

  it.each(['denied', 'unavailable'] as const)('sends nothing when location is %s', async (problem) => {
    await beat({ problem });
    expect(handlers.send).not.toHaveBeenCalled();
    expect(handlers.report).toHaveBeenLastCalledWith(problem);
  });

  it('asks the server on each heartbeat only in the background', async () => {
    await beat({ problem: 'unavailable' });
    expect(handlers.check).not.toHaveBeenCalled();
    page.visibilityState = 'hidden';
    await beat({ problem: 'unavailable' });
    expect(handlers.check).toHaveBeenCalledOnce();
  });

  it('counts for the diagnostics what happens while hidden', async () => {
    const { readDiagnostics } = await import('./backgroundDiagnostics');
    page.visibilityState = 'hidden';
    handlers.send.mockImplementationOnce(async (_, onFailure) => {
      onFailure({ status: 403, code: '42501' });
      return false;
    });
    await beat();
    await moved();
    await pass(30_000);
    await beat();
    const js = readDiagnostics();
    expect([js.beat.count, js.plugin.count, js.skippedRecent.count]).toEqual([2, 1, 1]);
    expect([js.started.count, js.succeeded.count, js.failed.count]).toEqual([2, 1, 1]);
    expect(js.codes).toEqual({ 'HTTP 403 42501': 1 });
  });

  it('stops the service and the heartbeat, and sends nothing afterwards', async () => {
    await stop();
    expect(native.heartbeat.stop).toHaveBeenCalled();
    expect(native.removeListener).toHaveBeenCalled();
    expect(native.geolocation.removeWatcher).toHaveBeenCalledWith({ id: 'watcher-1' });
    expect(stored.size).toBe(0);
    await beat();
    await moved();
    expect(handlers.send).not.toHaveBeenCalled();
  });
});

describe('stopping before the native side has answered', () => {
  it('does not start after the permission dialog', async () => {
    let allow!: (value: object) => void;
    native.heartbeat.prepare.mockReturnValue(new Promise((resolve) => (allow = resolve)));
    await start();
    await stop();
    allow({ location: true, notifications: true });
    await pass(0);
    expect(native.geolocation.addWatcher).not.toHaveBeenCalled();
    expect(native.heartbeat.start).not.toHaveBeenCalled();
  });

  it('removes a watcher that was still being added', async () => {
    let added!: (id: string) => void;
    native.geolocation.addWatcher.mockReturnValue(new Promise((resolve) => (added = resolve)));
    await start();
    await stop();
    added('watcher-2');
    await pass(0);
    expect(native.heartbeat.start).not.toHaveBeenCalled();
    expect(native.geolocation.removeWatcher).toHaveBeenCalledWith({ id: 'watcher-2' });
  });
});

describe('without the notification permission', () => {
  beforeEach(async () => {
    native.heartbeat.prepare.mockResolvedValue({ location: true, notifications: false });
    await start();
  });

  it('shares with the app on screen only, and says so', async () => {
    expect(native.geolocation.addWatcher).not.toHaveBeenCalled();
    expect(native.heartbeat.start).not.toHaveBeenCalled();
    expect(handlers.send).toHaveBeenCalledOnce();
    expect(handlers.report).toHaveBeenLastCalledWith('foreground_only');
    page.visibilityState = 'hidden';
    await pass(600_000);
    expect(handlers.send).toHaveBeenCalledOnce();
    page.visibilityState = 'visible';
    onVisibility.forEach((run) => run());
    await pass(0);
    expect(handlers.send).toHaveBeenCalledTimes(2);
  });

  it('stops', async () => {
    await stop();
    await pass(600_000);
    expect(handlers.send).toHaveBeenCalledOnce();
    expect(onVisibility.size).toBe(0);
  });
});

describe('after a reload of the web view', () => {
  beforeEach(() => stored.set('biogrid.locationWatcher', 'watcher-0'));

  it('removes what was left running', async () => {
    native.heartbeat.stop.mockResolvedValue({ wasRunning: true });
    sharing.clearLeftoverSharing();
    await pass(0);
    expect(native.geolocation.removeWatcher).toHaveBeenCalledWith({ id: 'watcher-0' });
    expect(stored.size).toBe(0);
  });

  it('does not touch the service in a new process', async () => {
    sharing.clearLeftoverSharing();
    await pass(0);
    expect(native.geolocation.removeWatcher).not.toHaveBeenCalled();
    expect(stored.size).toBe(0);
  });
});
