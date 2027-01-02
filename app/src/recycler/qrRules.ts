import type { Notice } from './offerRules';

/** Only a blank text is held back; any other text goes to the server as read. */
export function canSubmitCode(text: string): boolean {
  return text.trim() !== '';
}

export const COLLECTED_NOTICE: Notice = { text: 'Recolección registrada.', tone: 'ok' };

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
