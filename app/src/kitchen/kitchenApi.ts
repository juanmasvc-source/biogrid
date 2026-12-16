import type { FillLevel, RequestStatus } from '../lib/database.types';
import { supabase } from '../lib/supabase';

export interface KitchenBin {
  id: string;
  label: string;
  fill_level: FillLevel;
  clean_confirmed: boolean;
  /** Most recent pickup request, if any. */
  request: { id: string; status: RequestStatus } | null;
}

/** Message for the user, or null on success. */
type ActionResult = Promise<string | null>;

const OFFLINE = 'No hay conexión. Revisa tu internet y vuelve a intentar.';

function toMessage(error: { code?: string }, status: number, fallback: string): string {
  if (status === 0) return OFFLINE;
  if (status === 401) return 'Tu sesión venció. Cierra sesión y vuelve a ingresar.';
  if (error.code === '23505') return 'Este contenedor ya tiene una solicitud en curso.';
  return fallback;
}

/** Bins of one organization; null when they could not be loaded. */
export async function fetchKitchenBins(orgId: string): Promise<KitchenBin[] | null> {
  if (!supabase) return null;
  const { data, error } = await supabase
    .from('bins')
    .select('id, label, fill_level, clean_confirmed, pickup_requests(id, status)')
    .eq('org_id', orgId)
    .order('label')
    .order('created_at', { referencedTable: 'pickup_requests', ascending: false })
    .limit(1, { referencedTable: 'pickup_requests' });

  if (error) return null;
  return data.map(({ pickup_requests, ...bin }) => ({
    ...bin,
    request: pickup_requests[0] ?? null,
  }));
}

export async function updateBin(
  binId: string,
  changes: { fill_level?: FillLevel; clean_confirmed: boolean },
): ActionResult {
  if (!supabase) return OFFLINE;
  const failed = 'No pudimos guardar el cambio. Vuelve a intentar.';
  const { data, error, status } = await supabase
    .from('bins')
    .update({ ...changes, updated_at: new Date().toISOString() })
    .eq('id', binId)
    .select('id');
  if (error) return toMessage(error, status, failed);
  return data.length === 0 ? failed : null;
}

export async function requestPickup(binId: string, userId: string): ActionResult {
  if (!supabase) return OFFLINE;
  const { error, status } = await supabase
    .from('pickup_requests')
    .insert({ bin_id: binId, created_by: userId });
  if (!error) return null;
  return toMessage(
    error,
    status,
    'No pudimos crear la solicitud. Revisa que el contenedor esté al 80-90 % y limpio.',
  );
}

export async function cancelRequest(requestId: string): ActionResult {
  if (!supabase) return OFFLINE;
  const { data, error, status } = await supabase
    .from('pickup_requests')
    .update({ status: 'cancelled', updated_at: new Date().toISOString() })
    .eq('id', requestId)
    .eq('status', 'pending_offer')
    .select('id');
  if (error) {
    return toMessage(error, status, 'No pudimos cancelar la solicitud. Vuelve a intentar.');
  }
  // No row matched: it was accepted or closed before the cancellation arrived.
  return data.length === 0
    ? 'La solicitud cambió antes de cancelarla. Revisa su estado actual.'
    : null;
}

/**
 * Calls `onChange` when a bin or request visible to the caller changes. The
 * payload is ignored on purpose: callers re-read only the columns they show.
 */
export function subscribeToKitchenChanges(orgId: string, onChange: () => void): () => void {
  const client = supabase;
  if (!client) return () => {};
  const channel = client
    .channel(`kitchen:${orgId}`)
    .on(
      'postgres_changes',
      { event: '*', schema: 'public', table: 'bins', filter: `org_id=eq.${orgId}` },
      onChange,
    )
    .on(
      'postgres_changes',
      { event: '*', schema: 'public', table: 'pickup_requests' },
      onChange,
    )
    .subscribe();
  return () => void client.removeChannel(channel);
}
