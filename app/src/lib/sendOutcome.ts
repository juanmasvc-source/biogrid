import type { SendFailure, SendResult } from './outbox';

/** Longest wait for a reply. A later reply is ignored, and sending again is safe. */
export const SEND_TIMEOUT_MS = 20_000;

interface Reply<T> {
  data: T | null;
  error: { code?: string } | null;
  status: number;
}

/**
 * Turns a reply into what the queue does next. Only a clear refusal ends an
 * entry: a lost reply, an expired session, or a server problem keeps it.
 */
export async function sendOutcome<T>(
  request: PromiseLike<Reply<T>>,
  read: (data: T) => { done: true; version?: string } | { done: false; reason: SendFailure },
): Promise<SendResult> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<Reply<T>>((resolve) => {
    timer = setTimeout(() => resolve({ data: null, error: {}, status: 0 }), SEND_TIMEOUT_MS);
  });
  const { data, error, status } = await Promise.race([request, timeout]).finally(() =>
    clearTimeout(timer),
  );
  if (!error && data !== null) {
    const answer = read(data);
    return answer.done
      ? { kind: 'done', version: answer.version }
      : { kind: 'failed', reason: answer.reason };
  }
  if (status === 0) return { kind: 'retry', cause: 'lost' };
  // Also what an expired token gets, because the client then sends as `anon`.
  if (status === 401) return { kind: 'retry', cause: 'session' };
  // 404: the function is not in this database yet. 408 and 429: busy.
  if (!error || status >= 500 || [404, 408, 429].includes(status)) {
    return { kind: 'retry', cause: 'server' };
  }
  return { kind: 'failed', reason: 'refused' };
}
