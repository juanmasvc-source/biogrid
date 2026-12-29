import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { withDeadline } from './deadlineFetch';

const stalled = () => new Promise<Response>(() => {});

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());

describe('withDeadline', () => {
  it('passes the answer through', async () => {
    const answer = new Response('ok');
    const send = vi.fn().mockResolvedValue(answer);
    await expect(withDeadline(send, 1_000)('https://example.invalid')).resolves.toBe(answer);
    expect(vi.getTimerCount()).toBe(0);
  });

  it('gives up on a stalled request', async () => {
    const result = withDeadline(stalled, 1_000)('https://example.invalid');
    const failed = expect(result).rejects.toMatchObject({ name: 'AbortError' });
    await vi.advanceTimersByTimeAsync(1_000);
    await failed;
  });

  it('honours an abort signal, which native fetch ignores', async () => {
    const controller = new AbortController();
    const result = withDeadline(stalled, 60_000)('https://example.invalid', {
      signal: controller.signal,
    });
    const failed = expect(result).rejects.toMatchObject({ name: 'AbortError' });
    controller.abort();
    await failed;
  });

  it('does not send when already aborted', async () => {
    const send = vi.fn();
    const signal = AbortSignal.abort();
    await expect(
      withDeadline(send, 1_000)('https://example.invalid', { signal }),
    ).rejects.toMatchObject({ name: 'AbortError' });
    expect(send).not.toHaveBeenCalled();
  });
});
