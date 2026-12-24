export type LeaveAction = 'end_shift' | 'sign_out';
export type LeaveChoice = 'keep' | 'release';

/** Every step resolves to a message for the user, or null on success. */
export interface LeaveSteps {
  endShift: () => Promise<string | null>;
  release: () => Promise<string | null>;
  signOut: () => Promise<string | null>;
}

/**
 * Ends the shift or signs out, keeping or releasing the accepted pickup.
 * Resolves to an error message, or null when everything was done.
 *
 * The shift ends before the release: otherwise the server could send a new
 * offer to someone who is leaving. Signing out waits for a requested release,
 * because it cannot be done afterwards; `signOut` itself ends the shift.
 */
export async function leaveShift(
  action: LeaveAction,
  choice: LeaveChoice,
  onShift: boolean,
  steps: LeaveSteps,
): Promise<string | null> {
  if (onShift && (action === 'end_shift' || choice === 'release')) {
    const error = await steps.endShift();
    if (error !== null) return error;
  }
  if (choice === 'release') {
    const error = await steps.release();
    if (error !== null) return error;
  }
  return action === 'sign_out' ? steps.signOut() : null;
}
