/**
 * Remembers that this device had the shift on, so a shift that the server ended
 * while the app was closed can be reported. The server decides the real state.
 */
const KEY = 'biogrid.shiftOn';

export function rememberShift(userId: string): void {
  try {
    localStorage.setItem(KEY, userId);
  } catch {
    // Without storage the only thing lost is that notice.
  }
}

export function recallShift(userId: string): boolean {
  try {
    return localStorage.getItem(KEY) === userId;
  } catch {
    return false;
  }
}

export function forgetShift(): void {
  try {
    localStorage.removeItem(KEY);
  } catch {
    // Nothing was stored.
  }
}
