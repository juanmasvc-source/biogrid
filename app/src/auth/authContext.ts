import { createContext, useContext } from 'react';
import type { Database } from '../lib/database.types';

export type Profile = Pick<
  Database['public']['Tables']['profiles']['Row'],
  'id' | 'org_id' | 'role' | 'display_name' | 'on_shift'
>;

export type AuthState =
  | { status: 'loading' }
  | { status: 'signed_out' }
  | { status: 'no_profile' }
  /** Signed in with a role that cannot read its own profile (distributor). */
  | { status: 'role_unavailable' }
  | { status: 'profile_error' }
  | { status: 'ready'; profile: Profile };

export interface AuthContextValue {
  state: AuthState;
  /** Known before the profile is loaded, and when it cannot be. */
  userId: string | null;
  /** Both actions resolve to a message for the user, or null on success. */
  signIn: (email: string, password: string) => Promise<string | null>;
  signOut: () => Promise<string | null>;
  /** `quiet` keeps the current screen until there is an answer. */
  reloadProfile: (quiet?: boolean) => void;
}

export const AuthContext = createContext<AuthContextValue | null>(null);

export function useAuth(): AuthContextValue {
  const value = useContext(AuthContext);
  if (!value) throw new Error('useAuth must be used inside AuthProvider');
  return value;
}
