import type { ContaminationReason, FillLevel, RequestStatus } from '../lib/database.types';
import type { BinChange, SendResult } from '../lib/outbox';
import { isOffline, OFFLINE, requestErrorMessage } from '../lib/requestErrors';
import { sendOutcome } from '../lib/sendOutcome';
import { supabase } from '../lib/supabase';

export interface KitchenRequest {
  id: string;
  status: RequestStatus;
  created_at: string;
  /** Above 1 when an earlier recycler could not collect. */
  dispatch_round: number;
  pickup_deadline: string | null;
  rejection_reason: ContaminationReason | null;
  rejection_note: string | null;
}

export interface KitchenBin {
  id: string;
  label: string;
  fill_level: FillLevel;
  clean_confirmed: boolean;
  /** Version of the bin, sent back with a change exactly as it was read. */
  updated_at: string;
  /** Most recent pickup request, if any. */
  request: KitchenRequest | null;
}

/** Message for the user, or null on success. */
type ActionResult = Promise<string | null>;

function toMessage(error: { code?: string }, status: number, fallback: string): string {
  if (error.code === '23505') return 'Este contenedor ya tiene una solicitud en curso.';
  return requestErrorMessage(status, fallback);
}

/** Bins of one organization; null when they could not be loaded. */
export async function fetchKitchenBins(orgId: string): Promise<KitchenBin[] | null> {
  if (!supabase) return null;
  const { data, error } = await supabase
    .from('bins')
    .select(
      'id, label, fill_level, clean_confirmed, updated_at, pickup_requests(id, status, created_at, dispatch_round, pickup_deadline, rejection_reason, rejection_note)',
    )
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

/**
 * Sends a level and its clean confirmation. The server applies them only if the
 * bin is still as this kitchen saw it, and recognizes a repeated send.
 */
export async function sendBinChange(change: BinChange): Promise<SendResult> {
  if (!supabase) return { kind: 'retry', cause: 'lost' };
  // Its earlier change is gone without an answer, so nothing tells what it was based on.
  if (change.baseVersion === null) return { kind: 'failed', reason: 'changed' };
  return sendOutcome(
    supabase.rpc('save_bin_state', {
      p_bin_id: change.binId,
      p_fill_level: change.fillLevel,
      p_clean_confirmed: change.clean,
      p_base_version: change.baseVersion,
      p_base_request_id: change.baseRequestId,
      p_change_id: change.id,
    }),
    ([{ outcome, version }]) =>
      outcome === 'saved'
        ? { done: true, version: version ?? undefined }
        : { done: false, reason: outcome },
  );
}

export async function requestPickup(binId: string, userId: string): ActionResult {
  if (!supabase || isOffline()) return OFFLINE;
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
  if (!supabase || isOffline()) return OFFLINE;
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
