import { useCallback, useEffect, useRef, useState } from 'react';
import { fetchKitchenBins, subscribeToKitchenChanges, type KitchenBin } from './kitchenApi';

const REFRESH_MS = 15_000;

/** Bins of an organization, kept fresh by Realtime with polling as a fallback. */
export function useKitchenBins(orgId: string) {
  const [bins, setBins] = useState<KitchenBin[] | null>(null);
  const [failed, setFailed] = useState(false);
  const lastCall = useRef(0);

  const refresh = useCallback(async () => {
    const call = ++lastCall.current;
    const next = await fetchKitchenBins(orgId);
    // Ignore answers that arrive after a newer refresh started.
    if (call !== lastCall.current) return;
    setFailed(next === null);
    if (next) setBins(next);
  }, [orgId]);

  useEffect(() => {
    void refresh();
    const unsubscribe = subscribeToKitchenChanges(orgId, () => void refresh());
    const timer = window.setInterval(() => void refresh(), REFRESH_MS);
    return () => {
      unsubscribe();
      window.clearInterval(timer);
    };
  }, [orgId, refresh]);

  return { bins, failed, refresh };
}
