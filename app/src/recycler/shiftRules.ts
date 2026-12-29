import { isNativeApp } from '../lib/platform';
import type { Notice } from './offerRules';

export type LocationStatus =
  /** Waiting for the browser permission, the GPS, or the first upload. */
  | 'locating'
  | 'shared'
  /** Android app without the notification permission: only with the app open. */
  | 'foreground_only'
  | 'denied'
  | 'unavailable'
  | 'send_failed';

/** What `sync_shift` (0014) answers. */
export type ShiftState = 'on' | 'off' | 'closed_stale' | 'other_device';

/** Shown when the app opens and the server still has the shift on. */
export const RESUMED_NOTICE: Notice = {
  text: 'Tu turno sigue activo desde antes. Si ya no vas a recoger, apágalo.',
  tone: 'warn',
};

/** Shown when the server says that a shift this screen counted on is not on. */
export function shiftEndedNotice(state: Exclude<ShiftState, 'on'>): Notice {
  const text = {
    closed_stale: 'Tu turno se apagó porque no hay una ubicación tuya de los últimos 10 minutos.',
    off: 'Tu turno se apagó. Si no fuiste tú, pasaron más de 10 minutos sin recibir tu ubicación o entraste en otro dispositivo.',
    other_device: 'Tu turno ahora está activo en otro dispositivo.',
  }[state];
  return { text, tone: 'warn' };
}

/** What the recycler needs to know about their location; null when off shift. */
export function shiftNotice(
  onShift: boolean,
  location: LocationStatus,
  native = isNativeApp,
): Notice | null {
  if (!onShift) return null;
  switch (location) {
    case 'locating':
      return { text: 'Buscando tu ubicación…', tone: 'neutral' };
    case 'shared':
      return {
        text: native
          ? 'Ubicación activa, también con la app minimizada. Para ver las ofertas, abre BioGrid.'
          : 'Ubicación activa. Mantén esta pantalla abierta para recibir ofertas.',
        tone: 'ok',
      };
    case 'foreground_only':
      return {
        text: 'Sin permiso de notificaciones, tu ubicación se comparte solo con BioGrid abierto. Actívalas en Ajustes > Aplicaciones > BioGrid > Notificaciones y vuelve a intentar.',
        tone: 'warn',
      };
    case 'denied':
      return {
        text: native
          ? 'BioGrid no tiene permiso para usar tu ubicación precisa, así que no recibirás ofertas. Permítelo en Ajustes > Aplicaciones > BioGrid > Permisos y vuelve a intentar.'
          : 'No diste permiso para usar tu ubicación, así que no recibirás ofertas. Actívalo en los ajustes del navegador y vuelve a intentar.',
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
