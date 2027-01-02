import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/** The native plugin and the server, faked. What a phone does is not covered here. */
const fake = vi.hoisted(() => ({
  emit: null as null | ((event: { installationId: string }) => void),
  plugin: { register: vi.fn(), unregister: vi.fn(), close: vi.fn(), addListener: vi.fn() },
  remove: vi.fn(),
  rpc: vi.fn(),
  platform: { isNativeApp: true },
}));
vi.mock('@capacitor/core', () => ({ registerPlugin: () => fake.plugin }));
vi.mock('../lib/supabase', () => ({ supabase: { rpc: fake.rpc } }));
vi.mock('../lib/platform', () => fake.platform);

let push: typeof import('./push');
let page: { visibilityState: string };
let onVisibility: Set<() => void>;
let stored: Map<string, string>;
const report = vi.fn();
const pass = (ms: number) => vi.advanceTimersByTimeAsync(ms);
const last = () => report.mock.lastCall?.[0];

async function watch() {
  const stop = push.watchOfferPush(report);
  await vi.dynamicImportSettled();
  await pass(0);
  return stop;
}

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.resetAllMocks();
  fake.platform.isNativeApp = true;
  onVisibility = new Set();
  stored = new Map();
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
  fake.plugin.addListener.mockImplementation(async (_, listener) => {
    fake.emit = listener;
    return { remove: fake.remove };
  });
  fake.plugin.register.mockImplementation(async () => {
    fake.emit?.({ installationId: 'FAKE-phone-1' });
    return { canAlert: true };
  });
  fake.plugin.unregister.mockResolvedValue(undefined);
  fake.plugin.close.mockResolvedValue(undefined);
  fake.rpc.mockResolvedValue({ data: true, error: null });
  push = await import('./push');
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('registering', () => {
  it('links the phone to the session and says that it is ready', async () => {
    await watch();
    expect(fake.rpc).toHaveBeenCalledWith('register_push_device', {
      p_installation_id: 'FAKE-phone-1',
    });
    expect(last()).toBe('ready');
    expect(push.isOfferPushReady()).toBe(true);
    await pass(60_000);
    expect(fake.plugin.register).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['Firebase is missing', () => fake.plugin.register.mockRejectedValueOnce(new Error('x'))],
    ['the server fails', () => fake.rpc.mockResolvedValueOnce({ data: null, error: { code: 'PGRST202' } })],
    ['the server refuses it', () => fake.rpc.mockResolvedValueOnce({ data: false, error: null })],
  ])('says so and tries again when %s', async (_, fail) => {
    fail();
    await watch();
    expect(last()).toBe('failed');
    expect(push.isOfferPushReady()).toBe(false);
    await pass(10_000);
    expect(last()).toBe('ready');
  });

  it('notices when the notifications are allowed later', async () => {
    fake.plugin.register.mockImplementationOnce(async () => {
      fake.emit?.({ installationId: 'FAKE-phone-1' });
      return { canAlert: false };
    });
    await watch();
    expect(last()).toBe('blocked');
    expect(push.isOfferPushReady()).toBe(false);
    onVisibility.forEach((run) => run());
    await pass(0);
    expect(last()).toBe('ready');
  });

  it('renews each time the app is shown; a failed renewal changes nothing', async () => {
    await watch();
    fake.rpc.mockResolvedValue({ data: null, error: { code: 'x' } });
    onVisibility.forEach((run) => run());
    await pass(0);
    expect(fake.rpc).toHaveBeenCalledTimes(2);
    expect(last()).toBe('ready');
  });

  it('stops with the shift', async () => {
    const stop = await watch();
    stop();
    await pass(0);
    expect(push.isOfferPushReady()).toBe(false);
    expect(fake.remove).toHaveBeenCalled();
    expect(onVisibility.size).toBe(0);
    report.mockClear();
    fake.emit?.({ installationId: 'FAKE-phone-1' });
    await pass(60_000);
    expect(report).not.toHaveBeenCalled();
  });
});

describe('without a session', () => {
  const forget = async () => {
    push.forgetPhone();
    await vi.dynamicImportSettled();
    await pass(0);
  };

  it('unregisters the phone once', async () => {
    (await watch())();
    await forget();
    await forget();
    expect(fake.plugin.unregister).toHaveBeenCalledTimes(1);
  });

  it('tries again later when Firebase could not be told', async () => {
    (await watch())();
    fake.plugin.unregister.mockRejectedValueOnce(new Error('offline'));
    await forget();
    await forget();
    expect(fake.plugin.unregister).toHaveBeenCalledTimes(2);
  });

  it('does not forget a phone that registered again meanwhile', async () => {
    (await watch())();
    let done = () => {};
    fake.plugin.unregister.mockReturnValueOnce(new Promise<void>((resolve) => (done = resolve)));
    await forget();
    (await watch())();
    done();
    await pass(0);
    await forget();
    expect(fake.plugin.unregister).toHaveBeenCalledTimes(2);
  });

  it('does not contact Firebase on a phone that never registered', async () => {
    await forget();
    expect(fake.plugin.unregister).not.toHaveBeenCalled();
  });
});

it('removes the notification of one offer', async () => {
  push.closeOfferNotification('offer-1');
  await vi.dynamicImportSettled();
  expect(fake.plugin.close).toHaveBeenCalledWith({ offerId: 'offer-1' });
});

it('does nothing on the web', async () => {
  fake.platform.isNativeApp = false;
  vi.resetModules();
  push = await import('./push');
  await watch();
  push.forgetPhone();
  push.closeOfferNotification('offer-1');
  await vi.dynamicImportSettled();
  for (const method of Object.values(fake.plugin)) expect(method).not.toHaveBeenCalled();
  expect(stored.size).toBe(0);
});
