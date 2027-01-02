import { ANSWER_NOTICE, CLOSED_NOTICE, type Notice, type OfferAnswer } from './offerRules';
import type { RecyclerWork } from './recyclerApi';

export const PICKUP_OVERDUE_NOTICE: Notice = {
  text: 'Se acabó el plazo para recoger. Buscamos otra recicladora.',
  tone: 'warn',
};
export const PICKUP_GONE_NOTICE: Notice = {
  text: 'Tu recolección ya no está activa.',
  tone: 'neutral',
};
export const RELEASED_NOTICE: Notice = {
  text: 'Liberaste la recolección. Buscamos otra recicladora.',
  tone: 'neutral',
};

export const REJECTED_NOTICE: Notice = {
  text: 'Registramos el rechazo. La cocina verá el motivo.',
  tone: 'ok',
};
export const REJECT_TOO_LATE_NOTICE: Notice = {
  text: 'Esta recolección ya no está activa. No se registró el rechazo.',
  tone: 'warn',
};

/**
 * Notice for something that changed on the server without the recycler doing
 * it. Undefined keeps the current notice; null clears it.
 */
export function changeNotice(
  previous: RecyclerWork | null,
  next: RecyclerWork,
  onShift: boolean,
  serverNowMs: number,
): Notice | null | undefined {
  const gone = previous?.pickups.find(
    (pickup) => !next.pickups.some((other) => other.request_id === pickup.request_id),
  );
  if (gone) {
    return Date.parse(gone.pickup_deadline) <= serverNowMs
      ? PICKUP_OVERDUE_NOTICE
      : PICKUP_GONE_NOTICE;
  }
  const before = previous?.offer?.offer_id ?? null;
  const after = next.offer?.offer_id ?? null;
  if (before === after) return undefined;
  if (after !== null) return null;
  // Accepted in another tab, or closed because the shift ended: not news.
  if (!onShift || next.pickups.length > 0) return null;
  return CLOSED_NOTICE;
}

/**
 * Notice for an answer. A recycler with a pickup receives no offers, so having
 * one right after "accept" means it worked, even if the reply was lost (error)
 * or a retry got `already_taken`.
 */
export function answerNotice(
  action: 'accept' | 'decline',
  result: { answer: OfferAnswer } | { error: string },
  hasPickup: boolean,
): Notice {
  if (action === 'accept' && hasPickup) return ANSWER_NOTICE.accepted;
  return 'error' in result ? { text: result.error, tone: 'err' } : ANSWER_NOTICE[result.answer];
}
