/** Nothing left the device. Only for actions that are never kept for later. */
export const OFFLINE = 'No se envió: no hay conexión. Revisa tu internet y vuelve a intentar.';

/** The request may have arrived: only its reply is known to be missing. */
export const UNCONFIRMED =
  'Sin señal: no se envió o no pudimos confirmarlo. No queda pendiente: revisa el estado y vuelve a intentar.';

/** True only when the device itself knows that it has no network. */
export function isOffline(): boolean {
  return typeof navigator !== 'undefined' && navigator.onLine === false;
}

/** Message for a failed Supabase request. supabase-js uses status 0 when there was no reply. */
export function requestErrorMessage(status: number, fallback: string): string {
  if (status === 0) return UNCONFIRMED;
  if (status === 401) return 'Tu sesión venció. Cierra sesión y vuelve a ingresar.';
  return fallback;
}
