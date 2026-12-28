import { useEffect, useRef } from 'react';
import { singleFlight } from './singleFlight';
import { supabase } from './supabase';

export const SWEEP_MS = 10_000;

/**
 * Asks the server to end stale shifts, to close overdue offers, pickups and
 * waits, and to retry waiting requests. Resolves to true when something changed. The server checks
 * every deadline itself, so calling it early, twice or never is safe.
 */
export async function sweepDispatch(): Promise<boolean> {
  if (!supabase) return false;
  const { data, error } = await supabase.rpc('process_expired_offers');
  return !error && data > 0;
}

/** Sweeps now and every `SWEEP_MS`, one call at a time. Returns a stop function. */
export function startSweeping(
  sweep: () => Promise<boolean>,
  onChanged: () => void,
  intervalMs = SWEEP_MS,
): () => void {
  let stopped = false;
  const run = singleFlight(async () => {
    const changed = await sweep();
    if (changed && !stopped) onChanged();
  });
  void run();
  const timer = setInterval(() => void run(), intervalMs);
  return () => {
    stopped = true;
    clearInterval(timer);
  };
}

/**
 * Keeps dispatch moving while a screen that depends on it is open. Production
 * has a cron job for this; biogrid-dev has none, so there it is what closes
 * the offers of a recycler who left.
 */
export function useDispatchSweep(active: boolean, onChanged: () => void): void {
  const latest = useRef(onChanged);
  useEffect(() => {
    latest.current = onChanged;
  }, [onChanged]);
  useEffect(() => {
    if (!active) return;
    return startSweeping(sweepDispatch, () => latest.current());
  }, [active]);
}
