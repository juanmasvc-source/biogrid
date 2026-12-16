import type { Notice } from './offerRules';

export type LocationStatus =
  /** Waiting for the browser permission, the GPS, or the first upload. */
  | 'locating'
  | 'shared'
  | 'denied'
  | 'unavailable'
  | 'send_failed';

/** What the recycler needs to know about their shift; null when off shift. */
export function shiftNotice(onShift: boolean, location: LocationStatus): Notice | null {
  if (!onShift) return null;
  switch (location) {
    case 'locating':
      return { text: 'Buscando tu ubicación…', tone: 'neutral' };
    case 'shared':
      return {
        text: 'Ubicación activa. Mantén esta pantalla abierta para recibir ofertas.',
        tone: 'ok',
      };
    case 'denied':
      return {
        text: 'No diste permiso para usar tu ubicación, así que no recibirás ofertas. Actívalo en los ajustes del navegador y vuelve a intentar.',
        tone: 'err',
      };
    case 'unavailable':
      return {
        text: 'No pudimos obtener tu ubicación, así que no recibirás ofertas. Activa el GPS del teléfono y vuelve a intentar.',
        tone: 'err',
      };
    case 'send_failed':
      return {
        text: 'No pudimos enviar tu ubicación, así que no recibirás ofertas. Revisa tu internet y vuelve a intentar.',
        tone: 'err',
      };
  }
}

export function canRetryLocation(location: LocationStatus): boolean {
  return location !== 'locating' && location !== 'shared';
}
