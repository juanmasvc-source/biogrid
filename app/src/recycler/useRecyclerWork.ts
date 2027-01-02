import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { sweepDispatch, useDispatchSweep } from '../lib/dispatchSweep';
import type { ContaminationReason } from '../lib/database.types';
import { serverNow } from '../lib/serverClock';
import { singleFlight } from '../lib/singleFlight';
import { closeOfferNotification } from '../push/push';
import { silenceOfferAlert, stopOfferAlert, syncOfferAlert } from './offerAlert';
import type { Notice } from './offerRules';
import { canSubmitCode, collectNotice, COLLECTED_NOTICE } from './qrRules';
import {
  answerOffer,
  collectBatch,
  fetchRecyclerWork,
  rejectPickup,
  releasePickup,
  subscribeToOffers,
  type RecyclerWork,
} from './recyclerApi';
import {
  answerNotice,
  changeNotice,
  REJECT_TOO_LATE_NOTICE,
  REJECTED_NOTICE,
  RELEASED_NOTICE,
} from './workNotices';

const REFRESH_MS = 5_000;
/** Margin for clock-estimate error, so the server also sees the offer as overdue. */
const EXPIRY_MARGIN_MS = 1_000;
/** Longest wait for a fresh answer before asking what to do with a pickup. */
const PICKUP_CHECK_MS = 4_000;

/** Offer and accepted pickup, kept fresh while on shift or while there is a pickup. */
export function useRecyclerWork(userId: string, onShift: boolean) {
  const [work, setWork] = useState<RecyclerWork | null>(null);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [answering, setAnswering] = useState(false);
  const [collecting, setCollecting] = useState(false);
  const [releasing, setReleasing] = useState(false);
  const [rejecting, setRejecting] = useState(false);

  const lastCall = useRef(0);
  /** Same value as `work`, readable from callbacks. */
  const current = useRef<RecyclerWork | null>(null);
  const shift = useRef(onShift);
  /** Actions being sent. Each one sets its own notice when it ends. */
  const acting = useRef(0);
  const expiryTimers = useRef(new Map<string, number>());

  const show = useCallback((next: RecyclerWork) => {
    current.current = next;
    setWork(next);
  }, []);

  /** Latest work, null when it could not be loaded, undefined when superseded. */
  const refresh = useCallback(async (): Promise<RecyclerWork | null | undefined> => {
    const call = ++lastCall.current;
    const next = await fetchRecyclerWork();
    // Ignore answers that arrive after a newer refresh started.
    if (call !== lastCall.current) return undefined;
    setFailed(next === null);
    if (!next) return null;

    if (acting.current === 0) {
      const change = changeNotice(current.current, next, shift.current, serverNow());
      if (change !== undefined) setNotice(change);
    }
    show(next);
    return next;
  }, [show]);

  useEffect(() => {
    shift.current = onShift;
    void refresh();
  }, [onShift, refresh]);

  // A pickup kept after the shift still has a deadline to follow.
  const active = onShift || (work?.pickups.length ?? 0) > 0;
  useEffect(() => {
    if (!active) return;
    const unsubscribe = subscribeToOffers(userId, () => void refresh());
    const timer = window.setInterval(() => void refresh(), REFRESH_MS);
    // Opened from the notification: show the offer now, not at the next turn.
    const refreshWhenVisible = () => {
      if (document.visibilityState === 'visible') void refresh();
    };
    document.addEventListener('visibilitychange', refreshWhenVisible);
    return () => {
      unsubscribe();
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', refreshWhenVisible);
    };
  }, [userId, active, refresh]);
  useDispatchSweep(active, () => void refresh());

  // Rings while the offer card is shown, and stops with it.
  const offer = work?.offer ?? null;
  const shownOffer = onShift ? offer : null;
  useEffect(() => syncOfferAlert(shownOffer), [shownOffer]);
  useEffect(() => stopOfferAlert, []);

  // Once an offer leaves the screen it is over, and so is its notification.
  const shownId = shownOffer?.offer_id;
  useEffect(() => {
    if (shownId) return () => closeOfferNotification(shownId);
  }, [shownId]);

  // When an offer runs out, ask the server to close it and escalate. The timer
  // outlives the card on purpose: the offer disappears at its deadline, before
  // the margin has passed.
  useEffect(() => {
    const timers = expiryTimers.current;
    if (!offer || timers.has(offer.offer_id)) return;
    const delay = Date.parse(offer.expires_at) - serverNow() + EXPIRY_MARGIN_MS;
    const timer = window.setTimeout(
      () => void sweepDispatch().then(refresh),
      Math.max(0, delay),
    );
    timers.set(offer.offer_id, timer);
  }, [offer, refresh]);

  useEffect(() => {
    const timers = expiryTimers.current;
    return () => {
      timers.forEach((timer) => window.clearTimeout(timer));
      timers.clear();
    };
  }, []);

  /** Hides something closed by the caller, so later refreshes do not report it. */
  const patch = useCallback(
    (change: Partial<RecyclerWork>) => {
      if (current.current) show({ ...current.current, ...change });
    },
    [show],
  );

  const answer = useMemo(
    () =>
      singleFlight(async (offerId: string, action: 'accept' | 'decline') => {
        // At the tap, without waiting for the server.
        silenceOfferAlert();
        acting.current += 1;
        setAnswering(true);
        setNotice(null);
        try {
          const result = await answerOffer(offerId, action);
          if ('answer' in result) patch({ offer: null, waiting: null });
          await refresh();
          const hasPickup = (current.current?.pickups.length ?? 0) > 0;
          setNotice(answerNotice(action, result, hasPickup));
        } finally {
          setAnswering(false);
          acting.current -= 1;
        }
      }),
    [patch, refresh],
  );

  // One collection at a time: a second scan or click while one is being sent
  // is ignored. Resolves to true when the pickup was recorded.
  const collect = useMemo(
    () =>
      singleFlight(async (qrText: string): Promise<boolean> => {
        if (!canSubmitCode(qrText)) return false;
        acting.current += 1;
        setCollecting(true);
        setNotice(null);
        try {
          const result = await collectBatch(qrText);
          if ('batchId' in result) patch({ pickups: [] });
          // The server rejects a late code but cannot hand the pickup over in
          // the same call.
          else if (result.failure === 'overdue') await sweepDispatch();
          const next = await refresh();
          if ('batchId' in result) {
            setNotice(COLLECTED_NOTICE);
            return true;
          }
          const stillHasPickup = next ? next.pickups.length > 0 : null;
          setNotice(collectNotice(result.failure, stillHasPickup));
          return false;
        } finally {
          setCollecting(false);
          acting.current -= 1;
        }
      }),
    [patch, refresh],
  );

  // A second call while one is pending gets the same result, not a new request.
  const pendingRelease = useRef<Promise<string | null> | null>(null);
  /** Resolves to a message for the user, or null on success. */
  const release = useCallback(
    (requestId: string): Promise<string | null> => {
      async function run() {
        acting.current += 1;
        setReleasing(true);
        setNotice(null);
        try {
          let error = await releasePickup(requestId);
          if (error === null) {
            const pickups = current.current?.pickups ?? [];
            patch({ pickups: pickups.filter((pickup) => pickup.request_id !== requestId) });
          }
          const next = await refresh();
          // The reply was lost, but the server did release it.
          if (next && !next.pickups.some((pickup) => pickup.request_id === requestId)) {
            error = null;
          }
          setNotice(error === null ? RELEASED_NOTICE : { text: error, tone: 'err' });
          return error;
        } finally {
          setReleasing(false);
          acting.current -= 1;
          pendingRelease.current = null;
        }
      }
      pendingRelease.current ??= run();
      return pendingRelease.current;
    },
    [patch, refresh],
  );

  const reject = useMemo(
    () =>
      singleFlight(async (requestId: string, reason: ContaminationReason, note: string) => {
        acting.current += 1;
        setRejecting(true);
        setNotice(null);
        try {
          let result = await rejectPickup(requestId, reason, note);
          if ('rejected' in result) {
            const pickups = current.current?.pickups ?? [];
            patch({ pickups: pickups.filter((pickup) => pickup.request_id !== requestId) });
          }
          const next = await refresh();
          // The reply was lost and the pickup is gone: rejected, or overdue?
          // Asking again is safe, and the server tells.
          if (
            'error' in result &&
            next &&
            !next.pickups.some((pickup) => pickup.request_id === requestId)
          ) {
            result = await rejectPickup(requestId, reason, note);
          }
          if ('error' in result) setNotice({ text: result.error, tone: 'err' });
          else setNotice(result.rejected ? REJECTED_NOTICE : REJECT_TOO_LATE_NOTICE);
        } finally {
          setRejecting(false);
          acting.current -= 1;
        }
      }),
    [patch, refresh],
  );

  /** The accepted pickup, read again; the last known one if that takes too long. */
  const checkPickup = useCallback(async () => {
    await Promise.race([
      refresh(),
      new Promise((resolve) => window.setTimeout(resolve, PICKUP_CHECK_MS)),
    ]);
    return current.current?.pickups[0] ?? null;
  }, [refresh]);

  return {
    offer: shownOffer,
    waiting: work?.waiting ?? null,
    pickups: work?.pickups ?? [],
    failed,
    notice,
    answering,
    answer,
    collecting,
    collect: async (qrText: string) => (await collect(qrText)) === true,
    releasing,
    release,
    rejecting,
    reject,
    checkPickup,
    refresh,
  };
}
