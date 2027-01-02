import type { ContaminationReason, Database } from '../lib/database.types';
import type { QrScan, SendResult } from '../lib/outbox';
import { isOffline, OFFLINE, requestErrorMessage } from '../lib/requestErrors';
import { sendOutcome } from '../lib/sendOutcome';
import { syncServerClock } from '../lib/serverClock';
import { supabase } from '../lib/supabase';
import type { OfferAnswer } from './offerRules';
import type { Position } from './position';
import type { ShiftState } from './shiftRules';

type Functions = Database['public']['Functions'];
export type PendingOffer = Functions['get_my_pending_offer']['Returns'][number];
export type ActivePickup = Functions['get_my_active_pickup']['Returns'][number];
export type WaitingNotice = Functions['get_my_waiting_notice']['Returns'][number];

export interface RecyclerWork {
  offer: PendingOffer | null;
  /** Another request waiting nearby, only while there is an offer. */
  waiting: WaitingNotice | null;
  pickups: ActivePickup[];
}

/** Message for the user, or null on success. */
export async function updateShift(userId: string, onShift: boolean): Promise<string | null> {
  if (!supabase) return OFFLINE;
  const failed = 'No pudimos cambiar tu turno. Vuelve a intentar.';
  const { data, error, status } = await supabase
    .from('profiles')
    .update({ on_shift: onShift, updated_at: new Date().toISOString() })
    .eq('id', userId)
    .select('id');
  if (error) return requestErrorMessage(status, failed);
  return data.length === 0 ? failed : null;
}

/** The server's view of the caller's shift; null when it could not be asked. */
export async function syncShift(reopening: boolean): Promise<ShiftState | null> {
  if (!supabase) return null;
  const { data, error } = await supabase.rpc('sync_shift', { p_reopening: reopening });
  return error ? null : data;
}

/** Ends the caller's shift if it is on. False when the server did not answer. */
export async function endShift(userId: string): Promise<boolean> {
  if (!supabase) return false;
  const { error } = await supabase
    .from('profiles')
    .update({ on_shift: false, updated_at: new Date().toISOString() })
    .eq('id', userId)
    .eq('on_shift', true)
    // Do not keep someone waiting on a stalled connection.
    .abortSignal(AbortSignal.timeout(5_000));
  return !error;
}

/**
 * Replaces the caller's own location row. The server stamps its time (0011),
 * and RLS rejects the row when off shift.
 */
export async function sendLocation(userId: string, position: Position): Promise<boolean> {
  if (!supabase) return false;
  const { error } = await supabase.from('recycler_locations').upsert({
    user_id: userId,
    location: `SRID=4326;POINT(${position.longitude} ${position.latitude})`,
  });
  return !error;
}

/** Current offer and accepted pickups; null when they could not be loaded. */
export async function fetchRecyclerWork(): Promise<RecyclerWork | null> {
  if (!supabase) return null;
  const [offer, pickups] = await Promise.all([
    supabase.rpc('get_my_pending_offer'),
    supabase.rpc('get_my_active_pickup'),
  ]);
  if (offer.error || pickups.error) return null;
  const hasOffer = offer.data.length > 0;
  const [waiting] = await Promise.all([
    hasOffer ? supabase.rpc('get_my_waiting_notice') : null,
    // Countdowns need the server clock before they are shown.
    hasOffer || pickups.data.length > 0 ? syncServerClock() : null,
  ]);
  return {
    offer: offer.data[0] ?? null,
    // Only a hint: failing to load it must not hide the offer.
    waiting: waiting?.data?.[0] ?? null,
    pickups: pickups.data,
  };
}

export async function answerOffer(
  offerId: string,
  action: 'accept' | 'decline',
): Promise<{ answer: OfferAnswer } | { error: string }> {
  if (!supabase || isOffline()) return { error: OFFLINE };
  const { data, error, status } = await supabase.rpc(
    action === 'accept' ? 'accept_offer' : 'decline_offer',
    { p_offer_id: offerId },
  );
  if (error) {
    return {
      error: requestErrorMessage(status, 'No pudimos enviar tu respuesta. Vuelve a intentar.'),
    };
  }
  return { answer: data };
}

/**
 * Sends the text read from the bin's QR (or typed by hand) as is, with the
 * pickup it was read for. The server checks both and records a single batch,
 * however many times it is sent.
 */
export async function sendScan(scan: QrScan): Promise<SendResult> {
  if (!supabase) return { kind: 'retry', cause: 'lost' };
  return sendOutcome(
    supabase.rpc('collect_pickup', { p_request_id: scan.requestId, p_qr_code: scan.qrText }),
    (answer) =>
      answer === 'collected' ? { done: true } : { done: false, reason: answer },
  );
}

/**
 * Gives up an accepted pickup. Message for the user, or null on success. A
 * pickup that is no longer theirs counts as success: there is nothing to undo.
 */
export async function releasePickup(requestId: string): Promise<string | null> {
  if (!supabase || isOffline()) return OFFLINE;
  const { error, status } = await supabase.rpc('release_pickup', { p_request_id: requestId });
  return error
    ? requestErrorMessage(status, 'No pudimos liberar la recolección. Vuelve a intentar.')
    : null;
}

/**
 * Rejects an accepted pickup because of contamination. `rejected: false` means
 * that it was no longer theirs, so nothing was recorded.
 */
export async function rejectPickup(
  requestId: string,
  reason: ContaminationReason,
  note: string,
): Promise<{ rejected: boolean } | { error: string }> {
  if (!supabase || isOffline()) return { error: OFFLINE };
  const { data, error, status } = await supabase.rpc('reject_pickup', {
    p_request_id: requestId,
    p_reason: reason,
    p_note: note.trim() || null,
  });
  if (error) {
    return {
      error: requestErrorMessage(status, 'No pudimos registrar el rechazo. Vuelve a intentar.'),
    };
  }
  return { rejected: data === 'rejected' };
}

/** Calls `onChange` when an offer addressed to the caller changes. */
export function subscribeToOffers(userId: string, onChange: () => void): () => void {
  const client = supabase;
  if (!client) return () => {};
  const channel = client
    .channel(`recycler:${userId}`)
    .on(
      'postgres_changes',
      {
        event: '*',
        schema: 'public',
        table: 'pickup_offers',
        filter: `recycler_id=eq.${userId}`,
      },
      onChange,
    )
    .subscribe();
  return () => void client.removeChannel(channel);
}
