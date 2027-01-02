import { isNativeApp } from '../lib/platform';
import type { PushStatus } from '../push/push';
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
  push: PushStatus | null = null,
): Notice | null {
  if (!onShift) return null;
  switch (location) {
    case 'locating':
      return { text: 'Buscando tu ubicación…', tone: 'neutral' };
    case 'shared':
      if (native) return pushNotice(push);
      return {
        text: 'Ubicación activa. Mantén esta pantalla abierta para recibir ofertas.',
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

/** The location is shared from the Android app: will an offer be noticed? */
function pushNotice(push: PushStatus | null): Notice {
  switch (push) {
    case 'ready':
      return {
        text: 'Ubicación activa. Te avisaremos de las ofertas también con la app minimizada o el teléfono bloqueado.',
        tone: 'ok',
      };
    case 'blocked':
      return {
        text: 'Ubicación activa, pero los avisos de ofertas están bloqueados o en silencio. Actívalos en Ajustes > Aplicaciones > BioGrid > Notificaciones > Ofertas.',
        tone: 'warn',
      };
    case 'failed':
      return {
        text: 'Ubicación activa, pero no pudimos activar los avisos. Mantén BioGrid abierto para ver las ofertas; seguiremos intentando.',
        tone: 'warn',
      };
    case null:
      return { text: 'Ubicación activa. Activando los avisos de ofertas…', tone: 'neutral' };
  }
}

export function canRetryLocation(location: LocationStatus): boolean {
  return location !== 'locating' && location !== 'shared';
}
