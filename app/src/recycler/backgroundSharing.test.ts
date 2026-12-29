import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/** The native plugin, faked. What the service does on a phone is not covered here. */
const native = vi.hoisted(() => ({
  emit: null as null | ((event: { status: string }) => void),
  plugin: { prepare: vi.fn(), start: vi.fn(), stop: vi.fn(), addListener: vi.fn() },
  removeListener: vi.fn(),
}));
vi.mock('@capacitor/core', () => ({ registerPlugin: () => native.plugin }));
const gps = vi.hoisted(() => ({ getPosition: vi.fn() }));
vi.mock('./position', () => gps);
const auth = vi.hoisted(() => ({ getSession: vi.fn() }));
vi.mock('../lib/supabase', () => ({
  supabase: { auth },
  supabaseProject: { url: 'https://example.invalid', anonKey: 'anon-key' },
}));

type Sharing = typeof import('./backgroundSharing');
let sharing: Sharing;
let page: { visibilityState: string };
let onVisibility: Set<() => void>;
const handlers = { send: vi.fn(), report: vi.fn(), check: vi.fn() };

const HERE = { latitude: 0, longitude: 0 };
const pass = (ms: number) => vi.advanceTimersByTimeAsync(ms);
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
  native.emit = null;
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
  native.plugin.prepare.mockResolvedValue({ location: true, notifications: true });
  native.plugin.start.mockResolvedValue(undefined);
  native.plugin.stop.mockResolvedValue(undefined);
  native.plugin.addListener.mockImplementation(async (_, listener) => {
    native.emit = listener;
    return { remove: native.removeListener };
  });
  auth.getSession.mockResolvedValue({ data: { session: { access_token: 'access-token' } } });
  handlers.send.mockResolvedValue(true);
  gps.getPosition.mockResolvedValue(HERE);
  sharing = await import('./backgroundSharing');
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('starting', () => {
  it('hands the session to the native service and sends nothing itself', async () => {
    await start();
    expect(native.plugin.start).toHaveBeenCalledWith({
      url: 'https://example.invalid',
      anonKey: 'anon-key',
      accessToken: 'access-token',
    });
    page.visibilityState = 'hidden';
    await pass(600_000);
    expect(handlers.send).not.toHaveBeenCalled();
    expect(gps.getPosition).not.toHaveBeenCalled();
  });

  it('listens before it starts, so the first status is not lost', async () => {
    await start();
    expect(native.plugin.addListener.mock.invocationCallOrder[0]).toBeLessThan(
      native.plugin.start.mock.invocationCallOrder[0],
    );
  });

  it('does not start the service without precise location', async () => {
    native.plugin.prepare.mockResolvedValue({ location: false, notifications: true });
    await start();
    expect(handlers.report).toHaveBeenCalledWith('denied');
    expect(native.plugin.start).not.toHaveBeenCalled();
  });

  it('does not start the service without a login session', async () => {
    auth.getSession.mockResolvedValue({ data: { session: null } });
    await start();
    expect(handlers.report).toHaveBeenCalledWith('send_failed');
    expect(native.plugin.start).not.toHaveBeenCalled();
  });

  it('says so when Android refuses the service', async () => {
    native.plugin.start.mockRejectedValue(new Error('not on screen'));
    await start();
    expect(handlers.report).toHaveBeenCalledWith('unavailable');
  });
});

describe('while sharing', () => {
  beforeEach(start);

  it.each(['shared', 'send_failed', 'denied', 'unavailable'])('shows the status %s', (status) => {
    native.emit?.({ status });
    expect(handlers.report).toHaveBeenLastCalledWith(status);
    expect(handlers.check).not.toHaveBeenCalled();
  });

  it('asks the server when the service says that the shift is over', () => {
    native.emit?.({ status: 'ended' });
    expect(handlers.check).toHaveBeenCalledOnce();
    expect(handlers.report).toHaveBeenLastCalledWith('send_failed');
  });

  it('stops the service at once and ignores what it says afterwards', async () => {
    sharing.stopBackgroundSharing();
    expect(native.plugin.stop).toHaveBeenCalledOnce();
    await pass(0);
    expect(native.removeListener).toHaveBeenCalledOnce();
    native.emit?.({ status: 'shared' });
    expect(handlers.report).not.toHaveBeenCalled();
  });

  it('starts again after the previous one has stopped', async () => {
    await start();
    const order = (mock: { mock: { invocationCallOrder: number[] } }) =>
      Math.max(...mock.mock.invocationCallOrder);
    expect(native.plugin.start).toHaveBeenCalledTimes(2);
    expect(order(native.plugin.stop)).toBeLessThan(order(native.plugin.start));
  });
});

describe('stopping before the native side has answered', () => {
  it('does not start after the permission dialog', async () => {
    let allow!: (value: object) => void;
    native.plugin.prepare.mockReturnValue(new Promise((resolve) => (allow = resolve)));
    await start();
    await stop();
    allow({ location: true, notifications: true });
    await pass(0);
    expect(native.plugin.start).not.toHaveBeenCalled();
  });

  it('does not start when the session arrives late', async () => {
    let answer!: (value: object) => void;
    auth.getSession.mockReturnValue(new Promise((resolve) => (answer = resolve)));
    await start();
    await stop();
    answer({ data: { session: { access_token: 'access-token' } } });
    await pass(0);
    expect(native.plugin.start).not.toHaveBeenCalled();
  });

  it('stops again a service that was still starting', async () => {
    let started!: () => void;
    native.plugin.start.mockReturnValue(new Promise<void>((resolve) => (started = resolve)));
    await start();
    await stop();
    native.plugin.stop.mockClear();
    started();
    await pass(0);
    expect(native.plugin.stop).toHaveBeenCalledOnce();
    expect(native.removeListener).toHaveBeenCalledOnce();
  });
});

describe('without the notification permission', () => {
  beforeEach(async () => {
    native.plugin.prepare.mockResolvedValue({ location: true, notifications: false });
    await start();
  });

  it('shares with the app on screen only, and says so', async () => {
    expect(native.plugin.start).not.toHaveBeenCalled();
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

  it('asks the server when a location is refused', async () => {
    handlers.send.mockResolvedValue(false);
    await pass(60_000);
    expect(handlers.report).toHaveBeenLastCalledWith('send_failed');
    expect(handlers.check).toHaveBeenCalledOnce();
  });

  it('stops', async () => {
    await stop();
    await pass(600_000);
    expect(handlers.send).toHaveBeenCalledOnce();
    expect(onVisibility.size).toBe(0);
  });
});

it('stops a service left behind by a reload of the web view', async () => {
  sharing.clearLeftoverSharing();
  await pass(0);
  expect(native.plugin.stop).toHaveBeenCalledOnce();
});
