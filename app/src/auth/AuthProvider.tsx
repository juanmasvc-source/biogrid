import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { supabase } from '../lib/supabase';
import { forgetPhone } from '../push/push';
import { endShift } from '../recycler/recyclerApi';
import { stopSharing } from '../recycler/sharing';
import { forgetShift } from '../recycler/shiftMemory';
import { AuthContext, type AuthContextValue, type AuthState } from './authContext';
import { endShiftThenSignOut } from './endShiftThenSignOut';

const NOT_CONFIGURED = 'La aplicación aún no está configurada. Contacta al administrador.';

async function loadProfile(userId: string): Promise<AuthState> {
  if (!supabase) return { status: 'signed_out' };

  const { data, error } = await supabase
    .from('profiles')
    .select('id, org_id, role, display_name, on_shift')
    .eq('id', userId)
    .maybeSingle();

  if (error) return { status: 'profile_error' };
  if (data) return { status: 'ready', profile: data };

  // RLS hides the profile row from distributors, so an empty result does not
  // prove that the profile is missing.
  const role = await supabase.rpc('current_user_role');
  if (role.error) return { status: 'profile_error' };
  return { status: role.data ? 'role_unavailable' : 'no_profile' };
}

function signInMessage(code: string | undefined, status: number | undefined): string {
  if (code === 'invalid_credentials') return 'El correo o la contraseña no son correctos.';
  if (status === 429) return 'Demasiados intentos. Espera unos minutos y vuelve a probar.';
  if (!status) return 'No hay conexión. Revisa tu internet y vuelve a intentar.';
  return 'No pudimos iniciar tu sesión. Vuelve a intentar en un momento.';
}

export function AuthProvider({ children }: { children: ReactNode }) {
  // undefined: the stored session has not been read yet. null: signed out.
  const [userId, setUserId] = useState<string | null | undefined>(
    supabase ? undefined : null,
  );
  const [attempt, setAttempt] = useState({ number: 0, quiet: false });
  const [loaded, setLoaded] = useState<{ key: string; state: AuthState } | null>(null);
  /** Set by a password sign-in until its shift has been turned off. */
  const freshSignIn = useRef(false);

  const key = userId ? `${userId}:${attempt.number}` : null;

  useEffect(() => {
    if (!supabase) return;
    // Only store the id here: calling Supabase inside this callback can deadlock.
    const { data } = supabase.auth.onAuthStateChange((_event, session) => {
      setUserId(session?.user.id ?? null);
      // The same person may sign in again: their shift must be read afresh.
      if (!session) {
        setLoaded(null);
        // Also when the session ends by itself (revoked or expired).
        stopSharing();
        forgetPhone();
      }
    });
    return () => data.subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!userId || !key) return;
    let active = true;
    async function load(id: string): Promise<AuthState> {
      // A password sign-in always starts with the shift off, before the screen
      // that would show it. If that fails, "retry" tries it again.
      if (freshSignIn.current) {
        if (!(await endShift(id))) return { status: 'profile_error' };
        freshSignIn.current = false;
        forgetShift();
      }
      return loadProfile(id);
    }
    void load(userId).then((state) => {
      if (active) setLoaded({ key, state });
    });
    return () => {
      active = false;
    };
  }, [userId, key]);

  const signIn = useCallback(async (email: string, password: string) => {
    if (!supabase) return NOT_CONFIGURED;
    // Before the call: the session is announced before it returns.
    freshSignIn.current = true;
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) freshSignIn.current = false;
    return error ? signInMessage(error.code, error.status) : null;
  }, []);

  const signOut = useCallback(async () => {
    const client = supabase;
    if (!client) return null;
    // At the tap, before waiting for the server.
    stopSharing();
    // For any role and any screen: ending a shift that is not on does nothing.
    const { error } = await endShiftThenSignOut(
      userId ? () => endShift(userId) : null,
      () => client.auth.signOut({ scope: 'local' }),
    );
    forgetShift();
    return error
      ? 'No pudimos cerrar tu sesión. Revisa tu conexión y vuelve a intentar.'
      : null;
  }, [userId]);

  const reloadProfile = useCallback(
    (quiet = false) => setAttempt(({ number }) => ({ number: number + 1, quiet })),
    [],
  );

  const value = useMemo<AuthContextValue>(() => {
    let state: AuthState = { status: 'loading' };
    if (userId === null) state = { status: 'signed_out' };
    else if (loaded && loaded.key === key) state = loaded.state;
    // Another try in the background, for the same user.
    else if (attempt.quiet && loaded && userId && loaded.key.startsWith(`${userId}:`)) {
      state = loaded.state;
    }
    return { state, userId: userId ?? null, signIn, signOut, reloadProfile };
  }, [userId, key, attempt.quiet, loaded, signIn, signOut, reloadProfile]);

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}
