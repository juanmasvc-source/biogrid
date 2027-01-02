import { isOffline } from '../lib/requestErrors';
import { supabase } from '../lib/supabase';
import { weighFailure, type WeighFailure } from './weighingRules';

/** A batch as the plant sees it. Only columns the plant may read (RLS + grants). */
export interface PlantBatch {
  id: string;
  qr_code: string;
  picked_up_at: string;
  arrived_at: string | null;
  weight_kg: number | null;
  tare_kg: number | null;
  /** Bin label, read through `pickup_requests` and `bins` (plant policies from 0006/0007). */
  bin_label: string | null;
}

export interface PlantBatches {
  /** `in_transit`, oldest pickup first. */
  arriving: PlantBatch[];
  /** Received since `sinceIso`, latest first. */
  weighedToday: PlantBatch[];
}

const COLUMNS = 'id, qr_code, picked_up_at, arrived_at, weight_kg, tare_kg, pickup_requests(bins(label))';

interface BatchRow extends Omit<PlantBatch, 'bin_label'> {
  pickup_requests: { bins: { label: string } | null } | null;
}

function toPlantBatch({ pickup_requests, ...batch }: BatchRow): PlantBatch {
  return { ...batch, bin_label: pickup_requests?.bins?.label ?? null };
}

/** Arriving batches and those weighed since `sinceIso`; null when they could not be loaded. */
export async function fetchPlantBatches(sinceIso: string): Promise<PlantBatches | null> {
  if (!supabase) return null;
  const [arriving, weighed] = await Promise.all([
    supabase
      .from('batches')
      .select(COLUMNS)
      .eq('status', 'in_transit')
      .order('picked_up_at', { ascending: true })
      .overrideTypes<BatchRow[], { merge: false }>(),
    supabase
      .from('batches')
      .select(COLUMNS)
      .gte('arrived_at', sinceIso)
      .order('arrived_at', { ascending: false })
      .overrideTypes<BatchRow[], { merge: false }>(),
  ]);
  if (arriving.error || weighed.error) return null;
  return {
    arriving: arriving.data.map(toPlantBatch),
    weighedToday: weighed.data.map(toPlantBatch),
  };
}

/**
 * Sends the weights to `receive_batch`. The server checks the role, the values
 * and that the batch is still `in_transit`, and stamps the arrival time.
 */
export async function weighBatch(
  batchId: string,
  grossKg: number,
  tareKg: number | null,
): Promise<{ ok: true } | { failure: WeighFailure }> {
  if (!supabase || isOffline()) return { failure: 'offline' };
  const { error, status } = await supabase.rpc('receive_batch', {
    p_batch_id: batchId,
    p_weight_kg: grossKg,
    p_tare_kg: tareKg,
  });
  if (error) return { failure: weighFailure(error.code, status) };
  return { ok: true };
}

/**
 * Calls `onChange` when a pickup request the plant may read changes. `batches`
 * is not in the Realtime publication, but a request turns `collected` in the
 * same transaction that creates its batch, so that event announces a new
 * arriving batch. Polling covers everything else.
 */
export function subscribeToPlantChanges(onChange: () => void): () => void {
  const client = supabase;
  if (!client) return () => {};
  const channel = client
    .channel('plant:arrivals')
    .on('postgres_changes', { event: '*', schema: 'public', table: 'pickup_requests' }, onChange)
    .subscribe();
  return () => void client.removeChannel(channel);
}
