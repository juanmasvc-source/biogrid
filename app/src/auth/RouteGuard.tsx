import type { ReactNode } from 'react';
import { Navigate } from 'react-router';
import { MessageScreen } from '../components/MessageScreen';
import type { UserRole } from '../lib/database.types';
import { resolveAccess } from './access';
import { useAuth } from './authContext';

interface RouteGuardProps {
  /** Omit on the root route: it sends each user to their own home. */
  role?: UserRole;
  children?: ReactNode;
}

export function RouteGuard({ role, children }: RouteGuardProps) {
  const { state, reloadProfile } = useAuth();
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
      return (
        <MessageScreen title="No pudimos cargar tu perfil" onRetry={reloadProfile}>
          Revisa tu conexión a internet y vuelve a intentar.
        </MessageScreen>
      );
  }
}
