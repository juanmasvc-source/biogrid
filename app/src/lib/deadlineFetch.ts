/**
 * The Android app sends requests with native HTTP (CapacitorHttp, ADR-0007),
 * whose `fetch` ignores `AbortSignal` and sets no deadline. Without one, a
 * request on a stalled connection would block every location after it.
 */
export function withDeadline(send: typeof fetch, ms: number): typeof fetch {
  return (input, init) =>
    new Promise((resolve, reject) => {
      const signal = init?.signal;
      const fail = () => reject(new DOMException('The request took too long.', 'AbortError'));
      if (signal?.aborted) {
        fail();
        return;
      }
      const timer = setTimeout(fail, ms);
      signal?.addEventListener('abort', fail, { once: true });
      send(input, init)
        .then(resolve, reject)
        .finally(() => {
          clearTimeout(timer);
          signal?.removeEventListener('abort', fail);
        });
    });
}
