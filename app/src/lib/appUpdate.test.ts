import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { watchForUpdates } from './appUpdate';

function fakePage() {
  const listeners = new Set<() => void>();
  return {
    hidden: false,
    addEventListener: (_type: string, fn: () => void) => void listeners.add(fn),
    removeEventListener: (_type: string, fn: () => void) => void listeners.delete(fn),
    show: () => listeners.forEach((fn) => fn()),
  };
}

describe('watchForUpdates', () => {
  beforeEach(() => void vi.useFakeTimers());
  afterEach(() => void vi.useRealTimers());

  function start(update: () => Promise<unknown>) {
    const page = fakePage();
    const stop = watchForUpdates({ update } as never, page as never, 1000);
    return { page, stop };
  }

  it('checks on every interval, also after a failed check', async () => {
    const update = vi.fn().mockRejectedValueOnce(new Error('offline')).mockResolvedValue(undefined);
    start(update);
    expect(update).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(2000);
    expect(update).toHaveBeenCalledTimes(2);
  });

  it('checks when the app is shown, not when it is hidden', () => {
    const update = vi.fn().mockResolvedValue(undefined);
    const { page } = start(update);
    page.hidden = true;
    page.show();
    expect(update).not.toHaveBeenCalled();
    page.hidden = false;
    page.show();
    expect(update).toHaveBeenCalledTimes(1);
  });

  it('stops', async () => {
    const update = vi.fn().mockResolvedValue(undefined);
    const { page, stop } = start(update);
    stop();
    page.show();
    await vi.advanceTimersByTimeAsync(5000);
    expect(update).not.toHaveBeenCalled();
  });
});
