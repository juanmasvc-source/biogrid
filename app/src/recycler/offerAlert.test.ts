import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

class FakeTone {
  frequency = { value: 0 };
  starts: number[] = [];
  stops: (number | undefined)[] = [];
  connect = (node: unknown) => node;
  disconnect = vi.fn();
  start = (at: number) => void this.starts.push(at);
  stop = (at?: number) => void this.stops.push(at);
  /** Stopped at once, not only scheduled to end. */
  get cut() {
    return this.stops.includes(undefined);
  }
}

const push = vi.hoisted(() => ({ isOfferPushReady: vi.fn(() => false) }));
vi.mock('../push/push', () => push);

let state: string;
let tones: FakeTone[];
const resume = vi.fn(() => Promise.resolve());
const vibrate = vi.fn();

class FakeAudioContext {
  destination = {};
  resume = resume;
  get currentTime() {
    return Date.now() / 1000;
  }
  get state() {
    return state;
  }
  createGain() {
    return {
      gain: { setValueAtTime: vi.fn(), exponentialRampToValueAtTime: vi.fn() },
      connect: vi.fn(),
    };
  }
  createOscillator() {
    const tone = new FakeTone();
    tones.push(tone);
    return tone;
  }
}

/** Fresh module state: the audio context lives for the whole page. */
const load = () => import('./offerAlert');
const offer = (id = 'offer-1', seconds = 30) => ({
  offer_id: id,
  expires_at: new Date(Date.now() + seconds * 1000).toISOString(),
});
const rings = () => vibrate.mock.calls.filter(([pattern]) => pattern !== 0).length;

/** An enabled alert that is already ringing. */
async function ringing(seconds = 30) {
  const alert = await load();
  alert.enableOfferAlert();
  const open = offer('offer-1', seconds);
  alert.syncOfferAlert(open);
  expect(rings()).toBe(1);
  return { ...alert, open };
}

function expectStopped() {
  const before = { rings: rings(), tones: tones.length };
  expect(tones.every((tone) => tone.cut)).toBe(true);
  expect(vibrate).toHaveBeenLastCalledWith(0);
  vi.advanceTimersByTime(60_000);
  expect({ rings: rings(), tones: tones.length }).toEqual(before);
}

beforeEach(() => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.clearAllMocks();
  state = 'running';
  tones = [];
  vi.stubGlobal('AudioContext', FakeAudioContext);
  vi.stubGlobal('navigator', { vibrate });
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('offer alert: with the app hidden', () => {
  const page = { visibilityState: 'hidden' };
  async function arrivesHidden(ready: boolean) {
    page.visibilityState = 'hidden';
    vi.stubGlobal('document', page);
    push.isOfferPushReady.mockReturnValue(ready);
    const alert = await load();
    alert.enableOfferAlert();
    alert.syncOfferAlert(offer());
  }

  it('leaves the sound to the notification until the app is shown', async () => {
    await arrivesHidden(true);
    vi.advanceTimersByTime(9_000);
    expect(rings()).toBe(0);
    page.visibilityState = 'visible';
    vi.advanceTimersByTime(3_000);
    expect(rings()).toBe(1);
  });

  it('rings by itself when the phone is not registered', async () => {
    await arrivesHidden(false);
    expect(rings()).toBe(1);
  });

  it('keeps ringing when an offer seen on screen is left behind', async () => {
    push.isOfferPushReady.mockReturnValue(true);
    await ringing();
    vi.stubGlobal('document', page);
    page.visibilityState = 'hidden';
    vi.advanceTimersByTime(3_000);
    expect(rings()).toBe(2);
  });
});

describe('offer alert: start and repetition', () => {
  it('plays one rising chime and a long vibration at once', async () => {
    await ringing();
    const notes = tones.filter((_, i) => i % 3 === 0).map((tone) => tone.frequency.value);
    expect(notes).toHaveLength(4);
    expect(notes).toEqual([...notes].sort((a, b) => a - b));
    expect(vibrate).toHaveBeenCalledExactlyOnceWith([700, 200, 700]);
  });

  it('repeats every 3 seconds, after the previous chime has ended', async () => {
    const { REPEAT_MS } = await ringing();
    expect(REPEAT_MS).toBe(3_000);
    const lastEnd = Math.max(...tones.map((tone) => tone.stops[0] ?? Infinity));
    expect(lastEnd).toBeLessThan((Date.now() + REPEAT_MS) / 1000);
    vi.advanceTimersByTime(2_999);
    expect(rings()).toBe(1);
    vi.advanceTimersByTime(1);
    expect(rings()).toBe(2);
    vi.advanceTimersByTime(3_000);
    expect(rings()).toBe(3);
  });

  it('never overlaps: refreshing the same offer does not start another chime', async () => {
    const { syncOfferAlert, open } = await ringing();
    const count = tones.length;
    syncOfferAlert({ ...open });
    expect(tones).toHaveLength(count);
    vi.advanceTimersByTime(3_000);
    expect(rings()).toBe(2);
  });

  it('cuts the old chime when another offer replaces it', async () => {
    const { syncOfferAlert } = await ringing();
    const old = [...tones];
    syncOfferAlert(offer('offer-2'));
    expect(old.every((tone) => tone.cut)).toBe(true);
    expect(rings()).toBe(2);
    vi.advanceTimersByTime(3_000);
    expect(rings()).toBe(3);
  });
});

describe('offer alert: stopping', () => {
  it('stops when the offer disappears or the shift is off', async () => {
    const { syncOfferAlert } = await ringing();
    syncOfferAlert(null);
    expectStopped();
  });

  it('stops by itself when the offer expires', async () => {
    await ringing(10);
    vi.advanceTimersByTime(9_999);
    expect(rings()).toBe(4);
    vi.advanceTimersByTime(1);
    expectStopped();
  });

  it('does not ring for an offer that has already expired', async () => {
    const { enableOfferAlert, syncOfferAlert } = await load();
    enableOfferAlert();
    syncOfferAlert(offer('offer-1', -1));
    vi.advanceTimersByTime(10_000);
    expect(rings()).toBe(0);
  });

  it('stays quiet for an answered offer that is still open, but not for the next', async () => {
    const { silenceOfferAlert, syncOfferAlert, open } = await ringing();
    silenceOfferAlert();
    syncOfferAlert({ ...open });
    expectStopped();
    syncOfferAlert(offer('offer-2'));
    expect(rings()).toBe(2);
  });

  it('stops when the screen is closed, and rings again if it is reopened', async () => {
    const { stopOfferAlert, syncOfferAlert, open } = await ringing();
    stopOfferAlert();
    expect(tones.every((tone) => tone.cut)).toBe(true);
    expect(vibrate).toHaveBeenLastCalledWith(0);
    syncOfferAlert(open);
    expect(rings()).toBe(2);
  });
});

describe('offer alert: waiting for a tap', () => {
  /** A page opened with the shift on: nobody has tapped yet. */
  async function untouched() {
    state = 'suspended';
    const activation = { hasBeenActive: false };
    vi.stubGlobal('navigator', { vibrate, userActivation: activation });
    const alert = await load();
    const changed = vi.fn();
    alert.subscribeAlertBlocked(changed);
    alert.enableOfferAlert();
    const tap = () => {
      activation.hasBeenActive = true;
      state = 'running';
      alert.enableOfferAlert();
    };
    return { ...alert, activation, changed, tap };
  }

  it('is blocked until a tap, and says when that changes', async () => {
    const { isAlertBlocked, changed, tap } = await untouched();
    expect(isAlertBlocked()).toBe(true);
    changed.mockClear();
    tap();
    expect(isAlertBlocked()).toBe(false);
    expect(changed).toHaveBeenCalled();
  });

  it('is not blocked when the browser allows sound by itself', async () => {
    const { enableOfferAlert, isAlertBlocked } = await load();
    enableOfferAlert();
    expect(isAlertBlocked()).toBe(false);
  });

  it('stays blocked while only the vibration waits for a tap', async () => {
    const { activation, isAlertBlocked, tap } = await untouched();
    state = 'running';
    expect(isAlertBlocked()).toBe(true);
    activation.hasBeenActive = true;
    expect(isAlertBlocked()).toBe(false);
    tap();
  });

  it('rings an open offer at the tap, and repeats counting from it', async () => {
    const { syncOfferAlert, tap } = await untouched();
    syncOfferAlert(offer());
    expect(tones).toHaveLength(0);
    vi.advanceTimersByTime(2_000);
    vibrate.mockClear();
    tap();
    expect(tones).toHaveLength(12);
    expect(rings()).toBe(1);
    vi.advanceTimersByTime(2_999);
    expect(rings()).toBe(1);
    vi.advanceTimersByTime(1);
    expect(rings()).toBe(2);
  });

  it('does not restart an offer that already sounds', async () => {
    const { enableOfferAlert } = await ringing();
    enableOfferAlert();
    expect(rings()).toBe(1);
  });

  it('does not ring at the tap for an answered offer', async () => {
    const { syncOfferAlert, silenceOfferAlert, tap } = await untouched();
    syncOfferAlert(offer());
    silenceOfferAlert();
    vibrate.mockClear();
    tap();
    expect(rings()).toBe(0);
    expect(tones).toHaveLength(0);
  });
});

describe('offer alert: browser limits', () => {
  it('only vibrates before the sound is enabled', async () => {
    const { syncOfferAlert } = await load();
    syncOfferAlert(offer());
    expect(tones).toHaveLength(0);
    expect(rings()).toBe(1);
  });

  it('resumes a suspended context on a tap, never queues late notes, then sounds', async () => {
    state = 'suspended';
    const { enableOfferAlert, syncOfferAlert } = await load();
    enableOfferAlert();
    expect(resume).toHaveBeenCalledOnce();
    syncOfferAlert(offer());
    expect(tones).toHaveLength(0);
    state = 'running';
    vi.advanceTimersByTime(3_000);
    expect(tones.length).toBeGreaterThan(0);
  });

  it('does not fail without Web Audio or vibration', async () => {
    vi.stubGlobal('AudioContext', undefined);
    vi.stubGlobal('navigator', {});
    const { enableOfferAlert, syncOfferAlert, stopOfferAlert } = await load();
    expect(() => {
      enableOfferAlert();
      syncOfferAlert(offer());
      stopOfferAlert();
    }).not.toThrow();
  });
});
