import { useEffect, type ReactNode } from 'react';
import { Navigate } from 'react-router';
import { MessageScreen } from '../components/MessageScreen';
import { usePendingCount } from '../lib/useOutbox';
import type { UserRole } from '../lib/database.types';
import { resolveAccess } from './access';
import { useAuth } from './authContext';

interface RouteGuardProps {
  /** Omit on the root route: it sends each user to their own home. */
  role?: UserRole;
  children?: ReactNode;
}

export function RouteGuard({ role, children }: RouteGuardProps) {
  const { state } = useAuth();
  const access = resolveAccess(state, role);

  switch (access.kind) {
    case 'allow':
      return children;
    case 'redirect':
      return <Navigate to={access.to} replace />;
    case 'loading':
      return (
        <main className="container">
          <p role="status">Cargando…</p>
        </main>
      );
    case 'no_profile':
      return (
        <MessageScreen title="Cuenta sin perfil">
          Tu cuenta aún no tiene un perfil asignado. Contacta al administrador.
        </MessageScreen>
      );
    case 'role_unavailable':
      return (
        <MessageScreen title="Rol no disponible">
          Tu rol todavía no está disponible en la aplicación. Contacta al administrador.
        </MessageScreen>
      );
    case 'profile_error':
      return <ProfileError />;
  }
}

const RETRY_MS = 15_000;

/**
 * Usually the app was opened without signal. It tries again by itself, because
 * what is waiting to be sent goes out from the user's own screen.
 */
function ProfileError() {
  const { userId, reloadProfile } = useAuth();
  const pending = usePendingCount(userId);

  useEffect(() => {
    const retry = () => reloadProfile(true);
    const timer = window.setInterval(retry, RETRY_MS);
    window.addEventListener('online', retry);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('online', retry);
    };
  }, [reloadProfile]);

  return (
    <MessageScreen title="No pudimos cargar tu perfil" onRetry={() => reloadProfile()}>
      Revisa tu conexión a internet. Volveremos a intentar solos.
      {pending > 0 &&
        ` Tienes ${pending === 1 ? '1 envío pendiente' : `${pending} envíos pendientes`}: sigue guardado en este equipo y se enviará cuando vuelva la señal.`}
    </MessageScreen>
  );
}
