import { OFFLINE } from '../lib/requestErrors';
import type { Notice } from './offerRules';

/**
 * Why `create_batch_from_qr` failed. The app never checks the code itself: the
 * server compares it with the recycler's accepted pickups.
 */
export type CollectFailure = 'no_match' | 'offline' | 'session' | 'forbidden' | 'empty' | 'failed';

/** Only a blank text is held back; any other text goes to the server as read. */
export function canSubmitCode(text: string): boolean {
  return text.trim() !== '';
}

/** Maps a Supabase error (SQLSTATE `code`, HTTP `status`) to a failure kind. */
export function collectFailure(code: string | undefined, status: number): CollectFailure {
  if (status === 0) return 'offline';
  if (status === 401) return 'session';
  if (code === 'P0002') return 'no_match';
  if (code === '42501') return 'forbidden';
  if (code === '22023') return 'empty';
  return 'failed';
}

export const COLLECTED_NOTICE: Notice = { text: 'Recolección registrada.', tone: 'ok' };

/**
 * Message for a failed collection. The server gives the same answer to a wrong
 * code and to a pickup that is no longer active, so `stillHasPickup` (read from
 * the server right after) tells them apart; null when it could not be read.
 */
export function collectNotice(failure: CollectFailure, stillHasPickup: boolean | null): Notice {
  switch (failure) {
    case 'no_match':
      if (stillHasPickup === true) {
        return {
          text: 'Este código QR no corresponde a tu recolección aceptada. Revisa el contenedor y vuelve a intentar.',
          tone: 'err',
        };
      }
      if (stillHasPickup === false) {
        return {
          text: 'Esta recolección ya no está vigente. Si acabas de escanearla, puede que ya esté registrada.',
          tone: 'warn',
        };
      }
      return {
        text: 'El código no corresponde a una recolección vigente. Revisa el contenedor y vuelve a intentar.',
        tone: 'err',
      };
    case 'offline':
      return { text: OFFLINE, tone: 'err' };
    case 'session':
      return { text: 'Tu sesión venció. Cierra sesión y vuelve a ingresar.', tone: 'err' };
    case 'forbidden':
      return { text: 'Tu cuenta no puede registrar recolecciones.', tone: 'err' };
    case 'empty':
      return { text: 'Escribe o escanea el código del contenedor.', tone: 'err' };
    case 'failed':
      return { text: 'No pudimos registrar la recolección. Vuelve a intentar.', tone: 'err' };
  }
}

/** Message when the camera cannot start. The manual field always stays available. */
export function cameraErrorMessage(error: unknown): string {
  const name = error instanceof Error || error instanceof DOMException ? error.name : '';
  const text = typeof error === 'string' ? error : error instanceof Error ? error.message : '';
  if (name === 'NotAllowedError' || name === 'SecurityError') {
    return 'No diste permiso para usar la cámara. Puedes escribir el código a mano.';
  }
  if (name === 'NotFoundError' || /camera not found/i.test(text)) {
    return 'No encontramos una cámara en este equipo. Escribe el código a mano.';
  }
  if (name === 'NotReadableError') {
    return 'Otra aplicación está usando la cámara. Ciérrala o escribe el código a mano.';
  }
  return 'No pudimos abrir la cámara. Escribe el código a mano.';
}

/**
 * Runs `task` only when no earlier run is still pending; extra calls (a double
 * scan or a double click) resolve to null without calling it.
 */
export function singleFlight<A extends unknown[], R>(
  task: (...args: A) => Promise<R>,
): (...args: A) => Promise<R | null> {
  let running = false;
  return async (...args) => {
    if (running) return null;
    running = true;
    try {
      return await task(...args);
    } finally {
      running = false;
    }
  };
}
