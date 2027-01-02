import { useCallback, useEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { useDispatchSweep } from '../lib/dispatchSweep';
import type { BinChange } from '../lib/outbox';
import { syncServerClock } from '../lib/serverClock';
import { fetchKitchenBins, subscribeToKitchenChanges, type KitchenBin } from './kitchenApi';
import { isActiveRequest } from './pickupRules';

const REFRESH_MS = 15_000;

/** Bins of an organization, kept fresh by Realtime with polling as a fallback. */
export function useKitchenBins(orgId: string) {
  const [bins, setBins] = useState<KitchenBin[] | null>(null);
  const [failed, setFailed] = useState(false);
  const lastCall = useRef(0);

  const refresh = useCallback(async () => {
    const call = ++lastCall.current;
    const [next] = await Promise.all([fetchKitchenBins(orgId), syncServerClock()]);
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

  /**
   * Shows a change that the server has just saved, with its version, so the next
   * change starts from it even before the list is read again.
   */
  const applySaved = useCallback(
    (change: BinChange, version: string) => {
      flushSync(() =>
        setBins(
          (current) =>
            current &&
            current.map((bin) =>
              bin.id === change.binId
                ? {
                    ...bin,
                    fill_level: change.fillLevel,
                    clean_confirmed: change.clean,
                    updated_at: version,
                  }
                : bin,
            ),
        ),
      );
      // Also discards an answer that left the server before the change.
      void refresh();
    },
    [refresh],
  );

  const hasActiveRequest =
    bins?.some((bin) => isActiveRequest(bin.request?.status ?? null)) ?? false;
  useDispatchSweep(hasActiveRequest, () => void refresh());

  return { bins, failed, refresh, applySaved };
}
