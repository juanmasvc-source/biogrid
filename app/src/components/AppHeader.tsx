import { useState } from 'react';
import logo from '../assets/logo.png';
import { useAuth } from '../auth/authContext';
import { usePendingCount } from '../lib/useOutbox';
import { SignOutWarning } from './SignOutWarning';

/** Brand bar with the sign-out button (all signed-in screens). */
export function AppHeader({
  confirmSignOut,
}: {
  /** Asked first; resolves to false when the screen takes over signing out. */
  confirmSignOut?: () => Promise<boolean>;
}) {
  const { signOut, userId } = useAuth();
  const pending = usePendingCount(userId);
  const [warning, setWarning] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSignOut() {
    setBusy(true);
    setError(null);
    setWarning(false);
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
          onClick={() => {
            if (pending > 0) setWarning(true);
            else void handleSignOut();
          }}
          disabled={busy}
        >
          {busy ? 'Cerrando…' : 'Cerrar sesión'}
        </button>
      </header>
      {warning && pending > 0 && (
        <SignOutWarning
          count={pending}
          busy={busy}
          onSignOut={() => void handleSignOut()}
          onCancel={() => setWarning(false)}
        />
      )}
      {error && (
        <p role="alert" className="notice err notice-bar">
          {error}
        </p>
      )}
    </>
  );
}
