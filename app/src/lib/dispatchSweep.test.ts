import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { startSweeping, sweepDispatch } from './dispatchSweep';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('./supabase', () => ({ supabase: { rpc } }));

describe('sweepDispatch', () => {
  it.each([
    [{ data: 0, error: null }, false],
    [{ data: 2, error: null }, true],
    [{ data: null, error: { code: '' } }, false],
  ])('reads %j', async (answer, changed) => {
    rpc.mockResolvedValueOnce(answer);
    await expect(sweepDispatch()).resolves.toBe(changed);
    expect(rpc).toHaveBeenCalledWith('process_expired_offers');
  });
});

describe('startSweeping', () => {
  beforeEach(() => void vi.useFakeTimers());
  afterEach(() => void vi.useRealTimers());

  it('sweeps at once and then periodically, until stopped', async () => {
    const sweep = vi.fn().mockResolvedValue(false);
    const onChanged = vi.fn();
    const stop = startSweeping(sweep, onChanged, 1000);
    expect(sweep).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(2000);
    expect(sweep).toHaveBeenCalledTimes(3);
    expect(onChanged).not.toHaveBeenCalled();
    stop();
    await vi.advanceTimersByTimeAsync(5000);
    expect(sweep).toHaveBeenCalledTimes(3);
  });

  it('reports a change', async () => {
    const onChanged = vi.fn();
    const stop = startSweeping(() => Promise.resolve(true), onChanged, 1000);
    await vi.advanceTimersByTimeAsync(0);
    expect(onChanged).toHaveBeenCalledTimes(1);
    stop();
  });

  it('never overlaps calls and ignores an answer after stopping', async () => {
    let finish: (changed: boolean) => void = () => {};
    const sweep = vi.fn(() => new Promise<boolean>((resolve) => (finish = resolve)));
    const onChanged = vi.fn();
    const stop = startSweeping(sweep, onChanged, 1000);
    await vi.advanceTimersByTimeAsync(5000);
    expect(sweep).toHaveBeenCalledTimes(1);
    stop();
    finish(true);
    await vi.advanceTimersByTimeAsync(0);
    expect(onChanged).not.toHaveBeenCalled();
  });
});
