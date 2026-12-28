import { useCallback, useEffect, useState } from 'react';
import { enableOfferAlert } from './offerAlert';
import { getPosition } from './position';
import { sendLocation, updateShift } from './recyclerApi';
import type { LocationStatus } from './shiftRules';

const REPORT_MS = 60_000;

/** Shift switch, and location reports while on shift with the app open. */
export function useShift(userId: string, initialOnShift: boolean) {
  const [onShift, setOnShift] = useState(initialOnShift);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [location, setLocation] = useState<LocationStatus>('locating');
  const [attempt, setAttempt] = useState(0);

  /** Resolves to a message for the user, or null on success. */
  const changeShift = useCallback(
    async (next: boolean): Promise<string | null> => {
      // Must run inside the tap, before any await.
      if (next) enableOfferAlert();
      setBusy(true);
      const message = await updateShift(userId, next);
      setError(message);
      if (message === null) {
        setLocation('locating');
        setOnShift(next);
      }
      setBusy(false);
      return message;
    },
    [userId],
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
  }, [userId, onShift, attempt]);

  return { onShift, busy, error, location, changeShift, retryLocation };
}
