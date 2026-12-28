import type { ReactElement } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// There is no DOM environment: the component is called as a function, so the
// store hook only reads the current value.
vi.mock('react', async (original) => ({
  ...(await original<typeof import('react')>()),
  useSyncExternalStore: (_subscribe: unknown, read: () => boolean) => read(),
}));

let state: string;
const vibrate = vi.fn();

class FakeAudioContext {
  currentTime = 0;
  destination = {};
  resume = () => Promise.resolve();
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
    return {
      frequency: { value: 0 },
      connect: (node: unknown) => node,
      disconnect: vi.fn(),
      start: vi.fn(),
      stop: vi.fn(),
    };
  }
}

const load = async () => ({
  ...(await import('./offerAlert')),
  ...(await import('./AlertUnlock')),
});
type Button = ReactElement<{ children: string; onClick: () => void }> | null;

beforeEach(() => {
  vi.resetModules();
  vi.useFakeTimers();
  vi.clearAllMocks();
  state = 'suspended';
  vi.stubGlobal('AudioContext', FakeAudioContext);
  vi.stubGlobal('navigator', { vibrate });
});
afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('AlertUnlock', () => {
  it('shows the button on shift while the sound is blocked', async () => {
    const { AlertUnlock } = await load();
    const button = AlertUnlock({ onShift: true }) as Button;
    expect(button?.props.children).toBe('Activar sonido y vibración');
  });

  it('shows nothing off shift', async () => {
    const { AlertUnlock } = await load();
    expect(AlertUnlock({ onShift: false })).toBeNull();
  });

  it('enables the alert, rings the open offer, and goes away', async () => {
    const { AlertUnlock, syncOfferAlert } = await load();
    syncOfferAlert({ offer_id: 'o1', expires_at: new Date(Date.now() + 30_000).toISOString() });
    const button = AlertUnlock({ onShift: true }) as Button;
    vibrate.mockClear();
    state = 'running';
    button?.props.onClick();
    expect(vibrate).toHaveBeenCalledWith([700, 200, 700]);
    expect(AlertUnlock({ onShift: true })).toBeNull();
  });
});
