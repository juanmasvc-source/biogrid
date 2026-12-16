import type { Database } from '../lib/database.types';

type Functions = Database['public']['Functions'];

export type OfferAnswer =
  | Functions['accept_offer']['Returns']
  | Functions['decline_offer']['Returns'];

export interface Notice {
  text: string;
  tone: 'ok' | 'warn' | 'err' | 'neutral';
}

/** Whole seconds left, never negative. Display only: the server decides. */
export function secondsLeft(expiresAt: string, serverNowMs: number): number {
  return Math.max(0, Math.ceil((Date.parse(expiresAt) - serverNowMs) / 1000));
}

export const ANSWER_NOTICE: Record<OfferAnswer, Notice> = {
  accepted: { text: '¡Listo! La recolección es tuya.', tone: 'ok' },
  declined: {
    text: 'Rechazaste la recolección. Seguirás recibiendo otras ofertas.',
    tone: 'neutral',
  },
  expired: {
    text: 'Se acabó el tiempo para responder. Te mostraremos la próxima oferta.',
    tone: 'warn',
  },
  already_taken: { text: 'Esta recolección ya no está disponible.', tone: 'warn' },
};

/** The offer closed before the recycler answered (timeout or cancellation). */
export const CLOSED_NOTICE: Notice = {
  text: 'La oferta se cerró. Te mostraremos la próxima.',
  tone: 'neutral',
};

/** Distances arrive rounded to 100 m, so 0 means "less than 50 m". */
export function formatDistance(meters: number | null): string {
  if (meters === null) return 'Distancia no disponible';
  if (meters < 100) return 'A menos de 100 m';
  if (meters < 1000) return `A unos ${meters} m`;
  return `A unos ${(meters / 1000).toFixed(1).replace('.', ',')} km`;
}
