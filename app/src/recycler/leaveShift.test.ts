import { describe, expect, it } from 'vitest';
import { leaveShift, type LeaveAction, type LeaveChoice } from './leaveShift';

async function run(
  action: LeaveAction,
  choice: LeaveChoice,
  { onShift = true, failing = '' }: { onShift?: boolean; failing?: string } = {},
) {
  const calls: string[] = [];
  const step = (name: string) => () => {
    calls.push(name);
    return Promise.resolve(name === failing ? `${name} failed` : null);
  };
  const error = await leaveShift(action, choice, onShift, {
    endShift: step('endShift'),
    release: step('release'),
    signOut: step('signOut'),
  });
  return { calls, error };
}

describe('leaveShift', () => {
  it.each([
    ['end_shift', 'keep', ['endShift']],
    ['end_shift', 'release', ['endShift', 'release']],
    // signOut ends the shift itself.
    ['sign_out', 'keep', ['signOut']],
    ['sign_out', 'release', ['endShift', 'release', 'signOut']],
  ] as const)('%s + %s runs %j', async (action, choice, calls) => {
    await expect(run(action, choice)).resolves.toEqual({ calls: [...calls], error: null });
  });

  it('does not end a shift that is already off', async () => {
    const { calls } = await run('sign_out', 'release', { onShift: false });
    expect(calls).toEqual(['release', 'signOut']);
  });

  it('stays signed in when the release fails', async () => {
    await expect(run('sign_out', 'release', { failing: 'release' })).resolves.toEqual({
      calls: ['endShift', 'release'],
      error: 'release failed',
    });
  });

  it('does not release when the shift could not be ended', async () => {
    await expect(run('end_shift', 'release', { failing: 'endShift' })).resolves.toEqual({
      calls: ['endShift'],
      error: 'endShift failed',
    });
  });
});
