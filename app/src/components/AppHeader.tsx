import { useState } from 'react';
import logo from '../assets/logo.png';
import { useAuth } from '../auth/authContext';

/** Brand bar with the sign-out button (all signed-in screens). */
export function AppHeader({
  confirmSignOut,
}: {
  /** Asked first; resolves to false when the screen takes over signing out. */
  confirmSignOut?: () => Promise<boolean>;
}) {
  const { signOut } = useAuth();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSignOut() {
    setBusy(true);
    setError(null);
    if (!confirmSignOut || (await confirmSignOut())) setError(await signOut());
    setBusy(false);
  }

  return (
    <>
      <header className="app-header">
        <img src={logo} alt="BioGrid" width={128} height={40} />
        <button
          type="button"
          className="btn btn-header"
          onClick={() => void handleSignOut()}
          disabled={busy}
        >
          {busy ? 'Cerrando…' : 'Cerrar sesión'}
        </button>
      </header>
      {error && (
        <p role="alert" className="notice err notice-bar">
          {error}
        </p>
      )}
    </>
  );
}
