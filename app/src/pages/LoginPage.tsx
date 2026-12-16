import { useState, type FormEvent } from 'react';
import { Navigate } from 'react-router';
import logo from '../assets/logo.png';
import { useAuth } from '../auth/authContext';

export function LoginPage() {
  const { state, signIn } = useAuth();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (state.status === 'loading') {
    return (
      <main className="container">
        <p role="status">Cargando…</p>
      </main>
    );
  }
  if (state.status !== 'signed_out') return <Navigate to="/" replace />;

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setError(await signIn(email.trim(), password));
    setBusy(false);
  }

  return (
    <>
      <header className="app-header app-header-center">
        <img src={logo} alt="BioGrid" width={192} height={60} />
      </header>
      <main className="container">
        <h1>Iniciar sesión</h1>
        <form className="form" onSubmit={(event) => void handleSubmit(event)}>
          <label htmlFor="email">Correo electrónico</label>
          <input
            id="email"
            type="email"
            autoComplete="username"
            required
            value={email}
            onChange={(event) => setEmail(event.target.value)}
          />
          <label htmlFor="password">Contraseña</label>
          <input
            id="password"
            type="password"
            autoComplete="current-password"
            required
            value={password}
            onChange={(event) => setPassword(event.target.value)}
          />
          {error && (
            <p role="alert" className="notice err">
              {error}
            </p>
          )}
          <button type="submit" className="btn btn-block" disabled={busy}>
            {busy ? 'Ingresando…' : 'Ingresar'}
          </button>
        </form>
      </main>
    </>
  );
}
