import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { singleFlight } from '../lib/singleFlight';
import {
  fetchPlantBatches,
  subscribeToPlantChanges,
  weighBatch,
  type PlantBatches,
} from './plantApi';
import { startOfLocalDay, WEIGH_NOTICE, WEIGHED_NOTICE, type Notice } from './weighingRules';

const REFRESH_MS = 15_000;

/** Batches for the plant, re-read every 15 s and when a pickup request changes. */
export function usePlantBatches() {
  const [batches, setBatches] = useState<PlantBatches | null>(null);
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [weighingId, setWeighingId] = useState<string | null>(null);
  const lastCall = useRef(0);

  const refresh = useCallback(async () => {
    const call = ++lastCall.current;
    const next = await fetchPlantBatches(startOfLocalDay(new Date()));
    // Ignore answers that arrive after a newer refresh started.
    if (call !== lastCall.current) return;
    setFailed(next === null);
    if (next) setBatches(next);
  }, []);

  useEffect(() => {
    void refresh();
    const unsubscribe = subscribeToPlantChanges(() => void refresh());
    const timer = window.setInterval(() => void refresh(), REFRESH_MS);
    return () => {
      unsubscribe();
      window.clearInterval(timer);
    };
  }, [refresh]);

  // One weighing at a time: a second click while one is being sent is ignored.
  // Resolves to true when the server recorded it.
  const weigh = useMemo(
    () =>
      singleFlight(
        async (batchId: string, grossKg: number, tareKg: number | null): Promise<boolean> => {
          setWeighingId(batchId);
          setNotice(null);
          try {
            const result = await weighBatch(batchId, grossKg, tareKg);
            if ('ok' in result) {
              // Move it now, so it cannot be weighed again while the list reloads.
              setBatches((current) => current && moveToWeighed(current, batchId, grossKg, tareKg));
              setNotice(WEIGHED_NOTICE);
            } else {
              setNotice(WEIGH_NOTICE[result.failure]);
            }
            await refresh();
            return 'ok' in result;
          } finally {
            setWeighingId(null);
          }
        },
      ),
    [refresh],
  );

  return {
    batches,
    failed,
    notice,
    weighingId,
    weigh: async (batchId: string, grossKg: number, tareKg: number | null) =>
      (await weigh(batchId, grossKg, tareKg)) === true,
    refresh,
  };
}

function moveToWeighed(
  current: PlantBatches,
  batchId: string,
  grossKg: number,
  tareKg: number | null,
): PlantBatches {
  const batch = current.arriving.find((item) => item.id === batchId);
  if (!batch) return current;
  return {
    arriving: current.arriving.filter((item) => item.id !== batchId),
    weighedToday: [
      { ...batch, weight_kg: grossKg, tare_kg: tareKg, arrived_at: new Date().toISOString() },
      ...current.weighedToday.filter((item) => item.id !== batchId),
    ],
  };
}
