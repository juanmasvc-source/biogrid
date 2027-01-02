import { afterEach, describe, expect, it, vi } from 'vitest';
import { SEND_TIMEOUT_MS, sendOutcome } from './sendOutcome';

const read = (answer: string) =>
  answer === 'yes' ? { done: true as const, version: 'v1' } : { done: false as const, reason: 'changed' as const };
const fail = (status: number, code = '') =>
  sendOutcome<string>(Promise.resolve({ data: null, error: { code }, status }), read);

afterEach(() => void vi.useRealTimers());

describe('sendOutcome', () => {
  it('passes on what the server decided', async () => {
    const reply = (data: string) => Promise.resolve({ data, error: null, status: 200 });
    await expect(sendOutcome(reply('yes'), read)).resolves.toEqual({ kind: 'done', version: 'v1' });
    await expect(sendOutcome(reply('no'), read)).resolves.toEqual({
      kind: 'failed',
      reason: 'changed',
    });
  });

  it.each([
    [0, 'lost'],
    [401, 'session'],
    [404, 'server'],
    [429, 'server'],
    [500, 'server'],
    [503, 'server'],
  ])('keeps the entry on status %i', async (status, cause) => {
    await expect(fail(status)).resolves.toEqual({ kind: 'retry', cause });
  });

  it('an expired token is not a refusal, although PostgreSQL answers 42501', async () => {
    await expect(fail(401, '42501')).resolves.toEqual({ kind: 'retry', cause: 'session' });
    await expect(fail(403, '42501')).resolves.toEqual({ kind: 'failed', reason: 'refused' });
  });

  it('gives up waiting for a stalled connection', async () => {
    vi.useFakeTimers();
    const result = sendOutcome<string>(new Promise(() => {}), read);
    await vi.advanceTimersByTimeAsync(SEND_TIMEOUT_MS);
    await expect(result).resolves.toEqual({ kind: 'retry', cause: 'lost' });
  });
});
