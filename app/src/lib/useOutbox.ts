import { useCallback, useEffect, useMemo, useRef, useSyncExternalStore } from 'react';
import { getOutbox, isPending, type OutboxEntry, type SendResult } from './outbox';

const RETRY_MS = 15_000;

export interface OutboxHandlers {
  send: (entry: OutboxEntry) => Promise<SendResult>;
  /** Just before the list is updated. Not called for an entry that stays pending. */
  onSettled: (entry: OutboxEntry, result: SendResult) => void;
}

/**
 * The user's queue, sent while the screen is open: at once, when the network
 * returns, when the app is shown, and every 15 seconds while something waits.
 */
export function useOutbox(userId: string, handlers: OutboxHandlers) {
  const outbox = useMemo(() => getOutbox(userId), [userId]);
  const state = useSyncExternalStore(outbox.subscribe, outbox.getState, outbox.getState);

  const latest = useRef(handlers);
  useEffect(() => {
    latest.current = handlers;
  });

  const open = useRef(false);
  const flush = useCallback(
    () =>
      void outbox.flush(
        (entry) => latest.current.send(entry),
        (entry, result) => latest.current.onSettled(entry, result),
        () => !open.current,
      ),
    [outbox],
  );

  useEffect(() => {
    open.current = true;
    outbox.reload();
    flush();
    const onShow = () => {
      if (document.visibilityState === 'visible') flush();
    };
    window.addEventListener('online', flush);
    window.addEventListener('storage', outbox.reload);
    document.addEventListener('visibilitychange', onShow);
    return () => {
      open.current = false;
      window.removeEventListener('online', flush);
      window.removeEventListener('storage', outbox.reload);
      document.removeEventListener('visibilitychange', onShow);
    };
  }, [outbox, flush]);

  const waiting = state.entries.some(isPending);
  useEffect(() => {
    if (!waiting) return;
    const timer = window.setInterval(flush, RETRY_MS);
    return () => window.clearInterval(timer);
  }, [waiting, flush]);

  const add = useCallback(
    (entry: OutboxEntry) => {
      outbox.add(entry);
      flush();
    },
    [outbox, flush],
  );
  const remove = useCallback((id: string) => outbox.remove(id), [outbox]);

  return { ...state, add, remove, flush };
}

/** How many sends a user has waiting, for screens that do not send them. */
export function usePendingCount(userId: string | null): number {
  const outbox = useMemo(() => (userId ? getOutbox(userId) : null), [userId]);
  return useSyncExternalStore(
    outbox?.subscribe ?? noSubscription,
    () => outbox?.getState().entries.filter(isPending).length ?? 0,
    () => outbox?.getState().entries.filter(isPending).length ?? 0,
  );
}

const noSubscription = () => () => {};
