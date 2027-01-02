import { act, createElement } from 'react';
import type { Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import type { QrScan, SendResult } from './outbox';

/** The hook with a fake network, and a component that draws nothing. */
const events = new Map<string, Set<() => void>>();
const fire = (name: string) => act(async () => events.get(name)?.forEach((run) => run()));
const listen = (name: string, run: () => void) => {
  if (!events.has(name)) events.set(name, new Set());
  events.get(name)!.add(run);
};
const unlisten = (name: string, run: () => void) => void events.get(name)?.delete(run);

const send = vi.fn<() => Promise<SendResult>>();
const onSettled = vi.fn();
let root: Root;
let queue: ReturnType<typeof import('./useOutbox').useOutbox>;
let pending: number;

const scan: QrScan = {
  kind: 'qr',
  id: 's1',
  requestId: 'r1',
  binLabel: 'A',
  qrText: 'QR',
  savedAt: 1,
  attempted: false,
};
const LOST: SendResult = { kind: 'retry', cause: 'lost' };
const pass = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms));

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.clearAllMocks();
  events.clear();
  const stored = new Map<string, string>();
  // There is no DOM library here: just enough for React to run effects.
  class HTMLIFrameElement {}
  const page = {
    nodeType: 9,
    visibilityState: 'visible',
    addEventListener: listen,
    removeEventListener: unlisten,
    activeElement: null,
  };
  vi.stubGlobal(
    'window',
    Object.assign(globalThis, {
      HTMLIFrameElement,
      document: page,
      addEventListener: listen,
      removeEventListener: unlisten,
    }),
  );
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => void stored.set(key, value),
    removeItem: (key: string) => void stored.delete(key),
  });
  const { createRoot } = await import('react-dom/client');
  const { useOutbox, usePendingCount } = await import('./useOutbox');
  function Probe() {
    queue = useOutbox('u1', { send, onSettled });
    pending = usePendingCount('u1');
    return null;
  }
  const container = { nodeType: 1, tagName: 'DIV', ownerDocument: page, addEventListener() {} };
  root = createRoot(container as unknown as Element);
  await act(async () => root.render(createElement(Probe)));

  send.mockResolvedValue(LOST);
  await act(async () => queue.add(scan));
  expect(send).toHaveBeenCalledTimes(1);
  expect(pending).toBe(1);
});
afterEach(async () => {
  await act(async () => root.unmount());
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it('sends by itself when the signal returns', async () => {
  send.mockResolvedValue({ kind: 'done' });
  await fire('online');
  expect(send).toHaveBeenCalledTimes(2);
  expect(onSettled).toHaveBeenCalledTimes(1);
  expect(pending).toBe(0);
});

it('sends when the app is shown again', async () => {
  await fire('visibilitychange');
  expect(send).toHaveBeenCalledTimes(2);
});

it('tries every 15 seconds while something waits, and then stops', async () => {
  await pass(15_000);
  expect(send).toHaveBeenCalledTimes(2);
  send.mockResolvedValue({ kind: 'done' });
  await pass(15_000);
  await pass(60_000);
  expect(send).toHaveBeenCalledTimes(3);
});

it('stops with the screen, as after signing out, and keeps what waits', async () => {
  await act(async () => root.unmount());
  await fire('online');
  await pass(60_000);
  expect(send).toHaveBeenCalledTimes(1);
  const { getOutbox } = await import('./outbox');
  expect(getOutbox('u1').getState().entries).toHaveLength(1);
});
