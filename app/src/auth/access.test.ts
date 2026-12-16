import { describe, expect, it } from 'vitest';
import type { UserRole } from '../lib/database.types';
import { resolveAccess, roleHomePath } from './access';
import type { AuthState } from './authContext';

function ready(role: UserRole): AuthState {
  return {
    status: 'ready',
    profile: { id: 'u1', org_id: null, role, display_name: 'Test', on_shift: false },
  };
}

describe('roleHomePath', () => {
  it.each([
    ['kitchen', '/cocina'],
    ['recycler', '/recicladora'],
    ['plant', '/planta'],
    ['distributor', null],
    ['admin', null],
  ] as const)('maps %s to %s', (role, path) => {
    expect(roleHomePath(role)).toBe(path);
  });
});

describe('resolveAccess', () => {
  it('sends a signed-out user to the login', () => {
    expect(resolveAccess({ status: 'signed_out' }, 'kitchen')).toEqual({
      kind: 'redirect',
      to: '/login',
    });
  });

  it('allows only the matching role', () => {
    expect(resolveAccess(ready('kitchen'), 'kitchen')).toEqual({ kind: 'allow' });
    expect(resolveAccess(ready('recycler'), 'kitchen')).toEqual({
      kind: 'redirect',
      to: '/recicladora',
    });
  });

  it('sends each role home from the root route', () => {
    expect(resolveAccess(ready('plant'))).toEqual({ kind: 'redirect', to: '/planta' });
  });

  it('never allows a role without a screen', () => {
    expect(resolveAccess(ready('admin'), 'kitchen')).toEqual({ kind: 'role_unavailable' });
    expect(resolveAccess(ready('distributor'))).toEqual({ kind: 'role_unavailable' });
  });

  it.each(['loading', 'no_profile', 'role_unavailable', 'profile_error'] as const)(
    'does not allow access while the status is %s',
    (status) => {
      expect(resolveAccess({ status }, 'kitchen')).toEqual({ kind: status });
    },
  );
});
