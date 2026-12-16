import { describe, expect, it, vi } from 'vitest';
import { endShiftThenSignOut } from './endShiftThenSignOut';

describe('endShiftThenSignOut', () => {
  it('waits for the shift to end before signing out', async () => {
    const steps: string[] = [];
    await endShiftThenSignOut(
      async () => {
        await Promise.resolve();
        steps.push('shift');
      },
      async () => void steps.push('sign out'),
    );
    expect(steps).toEqual(['shift', 'sign out']);
  });

  it('signs out even when ending the shift fails', async () => {
    const signOut = vi.fn().mockResolvedValue(null);
    const endShift = vi.fn().mockRejectedValue(new Error('offline'));
    await expect(endShiftThenSignOut(endShift, signOut)).resolves.toBeNull();
    expect(signOut).toHaveBeenCalledOnce();
  });

  it('only signs out when there is no shift to end', async () => {
    const signOut = vi.fn().mockResolvedValue('message');
    await expect(endShiftThenSignOut(null, signOut)).resolves.toBe('message');
  });
});
