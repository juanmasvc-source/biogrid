import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { serverNow } from '../lib/serverClock';
import { ANSWER_NOTICE, CLOSED_NOTICE, type Notice } from './offerRules';
import { singleFlight } from '../lib/singleFlight';
import { canSubmitCode, collectNotice, COLLECTED_NOTICE } from './qrRules';
import {
  answerOffer,
  collectBatch,
  fetchRecyclerWork,
  processExpiredOffers,
  subscribeToOffers,
  type RecyclerWork,
} from './recyclerApi';

const REFRESH_MS = 5_000;
/** Margin for clock-estimate error, so the server also sees the offer as overdue. */
const EXPIRY_MARGIN_MS = 1_000;

/** Offer and accepted pickups, kept fresh by Realtime and polling while on shift. */
export function useRecyclerWork(userId: string, onShift: boolean) {
  const [work, setWork] = useState<RecyclerWork | null>(null);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [answering, setAnswering] = useState(false);
  const [collecting, setCollecting] = useState(false);

  const lastCall = useRef(0);
  const shownOffer = useRef<string | null>(null);
  const isAnswering = useRef(false);
  const expiryTimers = useRef(new Map<string, number>());

  /** Latest work, null when it could not be loaded, undefined when superseded. */
  const refresh = useCallback(async (): Promise<RecyclerWork | null | undefined> => {
    const call = ++lastCall.current;
    const next = await fetchRecyclerWork();
    // Ignore answers that arrive after a newer refresh started.
    if (call !== lastCall.current) return undefined;
    setFailed(next === null);
    if (!next) return null;

    const nextOffer = next.offer?.offer_id ?? null;
    if (nextOffer !== shownOffer.current && !isAnswering.current) {
      setNotice(nextOffer === null ? CLOSED_NOTICE : null);
    }
    shownOffer.current = nextOffer;
    setWork(next);
    return next;
  }, []);

  useEffect(() => {
    void refresh();
    if (!onShift) return;
    const unsubscribe = subscribeToOffers(userId, () => void refresh());
    const timer = window.setInterval(() => void refresh(), REFRESH_MS);
    return () => {
      unsubscribe();
      window.clearInterval(timer);
    };
  }, [userId, onShift, refresh]);

  // When an offer runs out, ask the server to close it and escalate. The timer
  // outlives the card on purpose: the offer disappears at its deadline, before
  // the margin has passed.
  const offer = work?.offer ?? null;
  useEffect(() => {
    const timers = expiryTimers.current;
    if (!offer || timers.has(offer.offer_id)) return;
    const delay = Date.parse(offer.expires_at) - serverNow() + EXPIRY_MARGIN_MS;
    const timer = window.setTimeout(
      () => void processExpiredOffers().then(refresh),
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

  const answer = useCallback(
    async (offerId: string, action: 'accept' | 'decline') => {
      isAnswering.current = true;
      setAnswering(true);
      setNotice(null);
      const result = await answerOffer(offerId, action);
      if ('answer' in result) {
        // Closed by this answer: hide it now, and do not report it as closed
        // when the next refresh no longer returns it.
        shownOffer.current = null;
        setWork((current) => current && { ...current, offer: null });
      }
      await refresh();
      setNotice(
        'error' in result ? { text: result.error, tone: 'err' } : ANSWER_NOTICE[result.answer],
      );
      setAnswering(false);
      isAnswering.current = false;
    },
    [refresh],
  );

  // One collection at a time: a second scan or click while one is being sent
  // is ignored. Resolves to true when the pickup was recorded.
  const collect = useMemo(
    () =>
      singleFlight(async (qrText: string): Promise<boolean> => {
        if (!canSubmitCode(qrText)) return false;
        setCollecting(true);
        setNotice(null);
        try {
          const result = await collectBatch(qrText);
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
        }
      }),
    [refresh],
  );

  return {
    offer: onShift ? offer : null,
    pickups: work?.pickups ?? [],
    failed,
    notice,
    answering,
    answer,
    collecting,
    collect: async (qrText: string) => (await collect(qrText)) === true,
    refresh,
  };
}
