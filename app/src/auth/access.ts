import type { UserRole } from '../lib/database.types';
import type { AuthState } from './authContext';

const ROLE_HOME: Partial<Record<UserRole, string>> = {
  kitchen: '/cocina',
  recycler: '/recicladora',
  plant: '/planta',
};

/** Home route of a role, or null when the app has no screen for it yet. */
export function roleHomePath(role: UserRole): string | null {
  return ROLE_HOME[role] ?? null;
}

export type Access =
  | { kind: 'allow' }
  | { kind: 'redirect'; to: string }
  | { kind: 'loading' }
  | { kind: 'no_profile' }
  | { kind: 'role_unavailable' }
  | { kind: 'profile_error' };

/**
 * Decides what a route shows. With no `requiredRole` (the root route), a
 * signed-in user is sent to their own home. This only drives navigation: data
 * access is enforced by RLS on the server.
 */
export function resolveAccess(state: AuthState, requiredRole?: UserRole): Access {
  switch (state.status) {
    case 'signed_out':
      return { kind: 'redirect', to: '/login' };
    case 'ready': {
      const home = roleHomePath(state.profile.role);
      if (home === null) return { kind: 'role_unavailable' };
      return state.profile.role === requiredRole
        ? { kind: 'allow' }
        : { kind: 'redirect', to: home };
    }
    default:
      return { kind: state.status };
  }
}
