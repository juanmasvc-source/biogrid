/**
 * Ends the shift (when there is one to end) and then signs out. Failing to end
 * the shift never blocks signing out. Returns the result of signing out.
 */
export async function endShiftThenSignOut<T>(
  endShift: (() => Promise<unknown>) | null,
  signOut: () => Promise<T>,
): Promise<T> {
  try {
    await endShift?.();
  } catch {
    // Dispatch ignores the last location after 3 minutes, and the server ends
    // the shift after 10 (0014).
  }
  return signOut();
}
