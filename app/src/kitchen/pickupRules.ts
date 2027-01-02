import { formatClockTime } from '../lib/clockTime';
import { contaminationReason } from '../lib/contamination';
import type { ContaminationReason, FillLevel, RequestStatus } from '../lib/database.types';

export const FILL_OPTIONS: readonly { value: FillLevel; label: string }[] = [
  { value: 'empty', label: 'Vacío' },
  { value: 'p50', label: '50 %' },
  { value: 'p75', label: '75 %' },
  { value: 'p80_90', label: '80-90 %' },
];

interface StatusNotice {
  text: string;
  tone: 'ok' | 'warn' | 'err' | 'neutral';
}

const REQUEST_STATUS: Record<Exclude<RequestStatus, 'expired'>, StatusNotice> = {
  pending_offer: { text: 'Buscando recicladora', tone: 'warn' },
  accepted: { text: 'Aceptada. Una recicladora pasará a recoger.', tone: 'ok' },
  collected: { text: 'Recogida', tone: 'ok' },
  rejected_contaminated: {
    text: 'No se recogió: había materiales no permitidos.',
    tone: 'err',
  },
  cancelled: { text: 'Cancelada', tone: 'neutral' },
};

const SEARCHING_AGAIN: StatusNotice = { text: 'Buscando otra recicladora', tone: 'warn' };

/** What the kitchen sees about its latest request. */
export function requestNotice(
  request: {
    status: RequestStatus;
    created_at: string;
    dispatch_round: number;
    pickup_deadline: string | null;
    rejection_reason: ContaminationReason | null;
  },
  serverNowMs: number,
): StatusNotice {
  if (request.status === 'pending_offer' && request.dispatch_round > 1) return SEARCHING_AGAIN;
  if (request.status === 'accepted' && request.pickup_deadline) {
    // The server reopens it within seconds of the deadline.
    if (Date.parse(request.pickup_deadline) <= serverNowMs) return SEARCHING_AGAIN;
    return {
      text: `Aceptada, recogen antes de las ${formatClockTime(request.pickup_deadline)}`,
      tone: 'ok',
    };
  }
  if (request.status === 'expired') {
    // The time tells a new failed attempt from the one before it.
    return {
      text: `Nadie pudo recoger el pedido de las ${formatClockTime(request.created_at)}. El equipo puede verlo. Puedes volver a pedir.`,
      tone: 'err',
    };
  }
  const reason = contaminationReason(request.rejection_reason);
  if (request.status === 'rejected_contaminated' && reason) {
    return {
      text: `No se recogió: había ${reason.found}. Corrígelo y vuelve a confirmar que está limpio.`,
      tone: 'err',
    };
  }
  return REQUEST_STATUS[request.status];
}

/** Same statuses as the one-active-request-per-bin index in migration 0001. */
export function isActiveRequest(status: RequestStatus | null): boolean {
  return status === 'pending_offer' || status === 'accepted';
}

/** Mirrors the server rules: the RLS insert policy and the one-active index. */
export function canRequestPickup(bin: {
  fill_level: FillLevel;
  clean_confirmed: boolean;
  requestStatus: RequestStatus | null;
}): boolean {
  return (
    bin.fill_level === 'p80_90' &&
    bin.clean_confirmed &&
    !isActiveRequest(bin.requestStatus)
  );
}
