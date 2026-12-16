export const OFFLINE = 'No hay conexión. Revisa tu internet y vuelve a intentar.';

/** Message for a failed Supabase request. supabase-js uses status 0 when offline. */
export function requestErrorMessage(status: number, fallback: string): string {
  if (status === 0) return OFFLINE;
  if (status === 401) return 'Tu sesión venció. Cierra sesión y vuelve a ingresar.';
  return fallback;
}
