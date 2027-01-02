import type { Database } from '../lib/database.types';
import { supabase } from '../lib/supabase';

export type UnattendedPickup =
  Database['public']['Functions']['get_unattended_pickups']['Returns'][number];

/** Bins whose last request ended without a recycler, oldest first; null when they could not be loaded. */
export async function fetchUnattendedPickups(): Promise<UnattendedPickup[] | null> {
  if (!supabase) return null;
  const { data, error } = await supabase.rpc('get_unattended_pickups');
  return error ? null : data;
}
