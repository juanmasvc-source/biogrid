import { useCallback, useEffect, useRef, useState } from 'react';
import { useDispatchSweep } from '../lib/dispatchSweep';
import { fetchUnattendedPickups, type UnattendedPickup } from './unattendedApi';

const REFRESH_MS = 15_000;

/**
 * Re-read every 15 s: RLS hides these requests from the plant, so Realtime
 * does not announce them. Kept apart from the batches, so a failure here does
 * not get in the way of weighing. The sweep closes a search whose kitchen and
 * recyclers have left the app; otherwise it would never reach this list where
 * no cron job runs.
 */
export function useUnattendedPickups() {
  const [pickups, setPickups] = useState<UnattendedPickup[] | null>(null);
  const [failed, setFailed] = useState(false);
  const lastCall = useRef(0);

  const refresh = useCallback(async () => {
    const call = ++lastCall.current;
    const next = await fetchUnattendedPickups();
    // Ignore answers that arrive after a newer refresh started.
    if (call !== lastCall.current) return;
    setFailed(next === null);
    if (next) setPickups(next);
  }, []);

  useEffect(() => {
    void refresh();
    const timer = window.setInterval(() => void refresh(), REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [refresh]);
  useDispatchSweep(true, () => void refresh());

  return { pickups, failed };
}
