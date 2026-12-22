import { describe, expect, it, vi } from 'vitest';
import { singleFlight } from './singleFlight';

describe('singleFlight', () => {
  it('ignores calls while the first one is pending (double scan or click)', async () => {
    let finish: (value: string) => void = () => {};
    const task = vi.fn<(code: string) => Promise<string>>(
      () => new Promise((resolve) => (finish = resolve)),
    );
    const once = singleFlight(task);

    const first = once('A');
    await expect(once('A')).resolves.toBeNull();
    await expect(once('B')).resolves.toBeNull();
    finish('done');
    await expect(first).resolves.toBe('done');
    expect(task).toHaveBeenCalledTimes(1);
  });

  it('allows a new call once the previous one ended, even after a failure', async () => {
    const task = vi.fn().mockRejectedValueOnce(new Error('boom')).mockResolvedValueOnce('ok');
    const once = singleFlight(task);
    await expect(once()).rejects.toThrow('boom');
    await expect(once()).resolves.toBe('ok');
    expect(task).toHaveBeenCalledTimes(2);
  });
});
