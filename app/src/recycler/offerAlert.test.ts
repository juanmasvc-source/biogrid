import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const start = vi.fn();
const resume = vi.fn(() => Promise.resolve());
let state: string;

class FakeAudioContext {
  currentTime = 0;
  destination = {};
  resume = resume;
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
    return { frequency: { value: 0 }, connect: (node: unknown) => node, start, stop: vi.fn() };
  }
}

/** Fresh module state: the audio context lives for the whole page. */
const load = () => import('./offerAlert');

beforeEach(() => {
  vi.resetModules();
  start.mockClear();
  resume.mockClear();
  state = 'running';
});
afterEach(() => void vi.unstubAllGlobals());

describe('offer alert', () => {
  it('plays and vibrates once the shift enabled it', async () => {
    const vibrate = vi.fn();
    vi.stubGlobal('AudioContext', FakeAudioContext);
    vi.stubGlobal('navigator', { vibrate });
    const { enableOfferAlert, playOfferAlert } = await load();
    enableOfferAlert();
    playOfferAlert();
    expect(start).toHaveBeenCalled();
    expect(vibrate).toHaveBeenCalledOnce();
  });

  it('stays silent, without failing, before it is enabled', async () => {
    vi.stubGlobal('AudioContext', FakeAudioContext);
    vi.stubGlobal('navigator', {});
    const { playOfferAlert } = await load();
    expect(() => playOfferAlert()).not.toThrow();
    expect(start).not.toHaveBeenCalled();
  });

  it('resumes a suspended context on a tap and never queues late tones', async () => {
    state = 'suspended';
    vi.stubGlobal('AudioContext', FakeAudioContext);
    vi.stubGlobal('navigator', {});
    const { enableOfferAlert, playOfferAlert } = await load();
    enableOfferAlert();
    expect(resume).toHaveBeenCalledOnce();
    playOfferAlert();
    expect(start).not.toHaveBeenCalled();
  });

  it('does nothing in a browser without Web Audio', async () => {
    vi.stubGlobal('AudioContext', undefined);
    const { enableOfferAlert } = await load();
    expect(() => enableOfferAlert()).not.toThrow();
  });
});
