import { act, createElement } from 'react';
import type { Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { QrScan } from '../lib/outbox';
import type { RecyclerWork } from './recyclerApi';

/** The hook with the real alert, a fake server, and a component that draws nothing. */
const api = vi.hoisted(() => ({
  fetchRecyclerWork: vi.fn(),
  answerOffer: vi.fn(),
  rejectPickup: vi.fn(),
  subscribeToOffers: () => () => {},
}));
vi.mock('./recyclerApi', () => api);
const push = vi.hoisted(() => ({
  closeOfferNotification: vi.fn(),
  isOfferPushReady: vi.fn(() => false),
}));
vi.mock('../push/push', () => push);

const vibrate = vi.fn();
const onVisibility = new Set<() => void>();
let root: Root;
let work: ReturnType<typeof import('./useRecyclerWork').useRecyclerWork>;
let render: (onShift: boolean) => Promise<void>;

const open = (): RecyclerWork =>
  ({
    offer: {
      offer_id: 'offer-1',
      expires_at: new Date(Date.now() + 30_000).toISOString(),
      approx_distance_m: 100,
      zone_label: null,
    },
    waiting: null,
    pickups: [],
  }) as RecyclerWork;
const none: RecyclerWork = { offer: null, waiting: null, pickups: [] };

const rings = () => vibrate.mock.calls.filter(([pattern]) => pattern !== 0).length;
const pass = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms));

beforeEach(async () => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.clearAllMocks();
  // There is no DOM library here: just enough for React to run effects.
  class HTMLIFrameElement {}
  const page = {
    nodeType: 9,
    visibilityState: 'visible',
    addEventListener: (name: string, run: () => void) => {
      if (name === 'visibilitychange') onVisibility.add(run);
    },
    removeEventListener: (_: string, run: () => void) => void onVisibility.delete(run),
    activeElement: null,
  };
  onVisibility.clear();
  vi.stubGlobal('window', Object.assign(globalThis, { HTMLIFrameElement, document: page }));
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.stubGlobal('navigator', { vibrate });
  const { createRoot } = await import('react-dom/client');
  const { useRecyclerWork } = await import('./useRecyclerWork');
  function Probe({ onShift }: { onShift: boolean }) {
    work = useRecyclerWork('user-1', onShift);
    return null;
  }
  const container = { nodeType: 1, tagName: 'DIV', ownerDocument: page, addEventListener() {} };
  root = createRoot(container as unknown as Element);
  render = (onShift) => act(async () => root.render(createElement(Probe, { onShift })));

  api.fetchRecyclerWork.mockResolvedValue(open());
  await render(true);
  expect(rings()).toBe(1);
});
afterEach(async () => {
  await act(async () => root.unmount());
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

async function expectStopped() {
  const before = rings();
  expect(vibrate).toHaveBeenLastCalledWith(0);
  await pass(12_000);
  expect(rings()).toBe(before);
}

it('keeps ringing every 3 seconds while refreshes bring the same offer', async () => {
  await pass(9_000);
  expect(rings()).toBe(4);
});

it.each(['accept', 'decline'] as const)('stops at the tap on %s, before the reply', async (action) => {
  api.answerOffer.mockReturnValue(new Promise(() => {}));
  act(() => void work.answer('offer-1', action));
  await expectStopped();
});

it('stops when the offer disappears', async () => {
  api.fetchRecyclerWork.mockResolvedValue(none);
  await act(() => work.refresh());
  await expectStopped();
});

it('removes the notification once the offer is over, not before', async () => {
  await act(() => work.refresh());
  expect(push.closeOfferNotification).not.toHaveBeenCalled();
  api.fetchRecyclerWork.mockResolvedValue(none);
  await act(() => work.refresh());
  expect(push.closeOfferNotification.mock.calls).toEqual([['offer-1']]);
});

it('reads the offer again as soon as the app is shown', async () => {
  const before = api.fetchRecyclerWork.mock.calls.length;
  await act(async () => onVisibility.forEach((run) => run()));
  expect(api.fetchRecyclerWork).toHaveBeenCalledTimes(before + 1);
});

it('stops when the shift is turned off', async () => {
  await render(false);
  await expectStopped();
});

it('stops when the screen closes, as after signing out', async () => {
  await act(async () => root.unmount());
  await expectStopped();
});

describe('rejecting for contamination', () => {
  const withPickup = {
    ...none,
    pickups: [{ request_id: 'r1', pickup_deadline: new Date(4e12).toISOString() }],
  } as RecyclerWork;

  beforeEach(async () => {
    api.rejectPickup.mockReset();
    api.fetchRecyclerWork.mockResolvedValue(withPickup);
    await act(() => work.refresh());
  });

  it('sends a double tap once and removes the pickup', async () => {
    api.rejectPickup.mockResolvedValue({ rejected: true });
    api.fetchRecyclerWork.mockResolvedValue(none);
    await act(() =>
      Promise.all([work.reject('r1', 'glass', 'x'), work.reject('r1', 'glass', 'x')]),
    );
    expect(api.rejectPickup.mock.calls).toEqual([['r1', 'glass', 'x']]);
    expect(work.pickups).toEqual([]);
    expect(work.notice?.text).toContain('Registramos el rechazo');
  });

  it('says that nothing was recorded when the pickup was no longer active', async () => {
    api.rejectPickup.mockResolvedValue({ rejected: false });
    api.fetchRecyclerWork.mockResolvedValue(none);
    await act(() => work.reject('r1', 'metal', ''));
    expect(work.notice?.text).toContain('No se registró el rechazo');
  });

  it('asks again when the reply was lost and the pickup is gone', async () => {
    api.rejectPickup
      .mockResolvedValueOnce({ error: 'offline' })
      .mockResolvedValueOnce({ rejected: true });
    api.fetchRecyclerWork.mockResolvedValue(none);
    await act(() => work.reject('r1', 'plastic', ''));
    expect(api.rejectPickup).toHaveBeenCalledTimes(2);
    expect(work.notice?.text).toContain('Registramos el rechazo');
  });

  it('keeps the pickup and explains the failure when it was not sent', async () => {
    api.rejectPickup.mockResolvedValue({ error: 'offline' });
    await act(() => work.reject('r1', 'plastic', ''));
    expect(api.rejectPickup).toHaveBeenCalledTimes(1);
    expect(work.pickups).toHaveLength(1);
    expect(work.notice).toEqual({ text: 'offline', tone: 'err' });
  });
});

describe('a code from the queue', () => {
  const scan: QrScan = {
    kind: 'qr',
    id: 's1',
    requestId: 'r1',
    binLabel: 'A',
    qrText: 'QR',
    savedAt: 1,
    attempted: true,
  };
  const withPickup = {
    ...none,
    pickups: [{ request_id: 'r1', pickup_deadline: new Date(4e12).toISOString() }],
  } as RecyclerWork;

  beforeEach(async () => {
    api.fetchRecyclerWork.mockResolvedValue(withPickup);
    await act(() => work.refresh());
  });

  it('confirms the collection and removes the pickup', async () => {
    api.fetchRecyclerWork.mockResolvedValue(none);
    await act(() => work.scanSettled(scan, { kind: 'done' }));
    expect(work.pickups).toEqual([]);
    expect(work.notice?.text).toBe('Recolección registrada.');
  });

  it('keeps the pickup when the code was wrong', async () => {
    await act(() => work.scanSettled(scan, { kind: 'failed', reason: 'wrong_code' }));
    expect(work.pickups).toHaveLength(1);
    expect(work.notice).toBeNull();
  });

  it('does not say that the pickup is gone while its code waits, nor ask about it', async () => {
    const { getOutbox } = await import('../lib/outbox');
    getOutbox('user-1').add(scan);
    let asked: unknown;
    await act(async () => void (asked = await work.checkPickup()));
    expect(asked).toBeNull();
    api.fetchRecyclerWork.mockResolvedValue(none);
    await act(() => work.refresh());
    expect(work.pickups).toEqual([]);
    expect(work.notice).toBeNull();
  });
});
