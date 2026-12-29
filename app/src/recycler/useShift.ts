import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { isNativeApp } from '../lib/platform';
import { singleFlight } from '../lib/singleFlight';
import { enableOfferAlert } from './offerAlert';
import type { Notice } from './offerRules';
import { getPosition } from './position';
import { sendLocation, syncShift, updateShift } from './recyclerApi';
import { shareInBackground } from './sharing';
import { forgetShift, recallShift, rememberShift } from './shiftMemory';
import { RESUMED_NOTICE, shiftEndedNotice, type LocationStatus } from './shiftRules';

const REPORT_MS = 60_000;
export const SHIFT_SYNC_MS = 30_000;

/**
 * Shift switch, and location reports while on shift: with the app open on the
 * web, and also minimized in the Android app (`backgroundSharing.ts`). The
 * server decides whether the shift is on: the screen asks when it opens, when
 * it comes back to the foreground, and every `SHIFT_SYNC_MS`.
 */
export function useShift(userId: string, initialOnShift: boolean) {
  // A stored "on" is shown only once the server confirms it.
  const [onShift, setOnShift] = useState(false);
  const [checking, setChecking] = useState(initialOnShift);
  const [shiftChange, setShiftChange] = useState<Notice | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [location, setLocation] = useState<LocationStatus>('locating');
  const [attempt, setAttempt] = useState(0);

  /** Same value as `onShift`, readable from callbacks. */
  const shown = useRef(false);
  /** True while someone believes this shift is on, so its end is news. */
  const expected = useRef(initialOnShift || recallShift(userId));
  /** The next answer is the first one since the app opened. */
  const reopening = useRef(true);
  /** Counts the switch taps: an answer asked for before one of them is stale. */
  const changes = useRef(0);
  const changing = useRef(false);

  const show = useCallback(
    (next: boolean) => {
      shown.current = next;
      expected.current = next;
      if (next) rememberShift(userId);
      else forgetShift();
      setChecking(false);
      setOnShift(next);
    },
    [userId],
  );

  const sync = useMemo(
    () =>
      singleFlight(async () => {
        if (changing.current) return;
        const seen = changes.current;
        const first = reopening.current;
        const state = await syncShift(first);
        // Without an answer nothing changes; the next call tries again.
        if (state === null || seen !== changes.current) return;
        reopening.current = false;
        if (state === 'on') {
          if (!shown.current) {
            setLocation('locating');
            setShiftChange(first ? RESUMED_NOTICE : null);
          }
          show(true);
          return;
        }
        if (expected.current) setShiftChange(shiftEndedNotice(state));
        show(false);
      }),
    [show],
  );

  useEffect(() => {
    function syncWhenVisible() {
      if (document.visibilityState === 'visible') void sync();
    }
    void sync();
    const timer = window.setInterval(() => void sync(), SHIFT_SYNC_MS);
    document.addEventListener('visibilitychange', syncWhenVisible);
    window.addEventListener('online', syncWhenVisible);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', syncWhenVisible);
      window.removeEventListener('online', syncWhenVisible);
    };
  }, [sync]);

  /** Resolves to a message for the user, or null on success. */
  const changeShift = useCallback(
    async (next: boolean): Promise<string | null> => {
      // Must run inside the tap, before any await.
      if (next) enableOfferAlert();
      changes.current += 1;
      changing.current = true;
      setBusy(true);
      const message = await updateShift(userId, next);
      changing.current = false;
      setError(message);
      if (message === null) {
        reopening.current = false;
        setShiftChange(null);
        setLocation('locating');
        show(next);
      }
      setBusy(false);
      return message;
    },
    [userId, show],
  );

  const retryLocation = useCallback(() => {
    setLocation('locating');
    setAttempt((n) => n + 1);
  }, []);

  // After a reload the shift is already on: the sound starts by itself if the
  // browser allows it, and otherwise at the next tap (see AlertUnlock).
  useEffect(() => {
    if (!onShift) return;
    enableOfferAlert();
    document.addEventListener('click', enableOfferAlert);
    return () => document.removeEventListener('click', enableOfferAlert);
  }, [onShift]);

  useEffect(() => {
    if (!onShift) return;
    if (isNativeApp) {
      return shareInBackground({
        send: (position, onFailure) => sendLocation(userId, position, onFailure),
        report: setLocation,
        check: () => void sync(),
      });
    }
    let active = true;
    let reporting = false;

    async function report() {
      // The permission prompt can stay open longer than one interval.
      if (reporting) return;
      reporting = true;
      const position = await getPosition();
      if (active) {
        if (typeof position === 'string') {
          setLocation(position);
        } else {
          const sent = await sendLocation(userId, position);
          if (active) setLocation(sent ? 'shared' : 'send_failed');
          // The server may have refused it because the shift is no longer ours.
          if (!sent) void sync();
        }
      }
      reporting = false;
    }

    function reportWhenVisible() {
      if (document.visibilityState === 'visible') void report();
    }

    void report();
    const timer = window.setInterval(() => void report(), REPORT_MS);
    document.addEventListener('visibilitychange', reportWhenVisible);
    return () => {
      active = false;
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', reportWhenVisible);
    };
  }, [userId, onShift, attempt, sync]);

  return {
    onShift,
    checking,
    shiftChange,
    busy,
    error,
    location,
    changeShift,
    retryLocation,
  };
}
