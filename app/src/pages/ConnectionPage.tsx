import { useCallback, useEffect, useState } from 'react';
import {
  checkSupabaseConnection,
  envStatus,
  type ReachabilityResult,
} from '../lib/supabase';

export function ConnectionPage() {
  const [checking, setChecking] = useState<boolean>(envStatus.isConfigured);
  const [result, setResult] = useState<ReachabilityResult>(() =>
    envStatus.isConfigured
      ? { state: 'not_configured', detail: 'Checking server response...' }
      : {
          state: 'not_configured',
          detail:
            'Configure VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY in app/.env.local to test connectivity.',
        },
  );

  const runCheck = useCallback(async () => {
    setChecking(true);
    const next = await checkSupabaseConnection();
    setResult(next);
    setChecking(false);
  }, []);

  useEffect(() => {
    if (envStatus.isConfigured) {
      void runCheck();
    }
  }, [runCheck]);

  const urlBadgeClass = !envStatus.hasUrl
    ? 'badge warn'
    : envStatus.hasValidUrl
      ? 'badge ok'
      : 'badge err';

  const urlLabel = !envStatus.hasUrl
    ? 'Not configured'
    : envStatus.hasValidUrl
      ? 'Configured'
      : 'Invalid URL format';

  const keyBadgeClass = envStatus.hasAnonKey ? 'badge ok' : 'badge warn';
  const keyLabel = envStatus.hasAnonKey ? 'Configured' : 'Not configured';

  const serverBadgeClass = checking
    ? 'badge warn'
    : result.state === 'online'
      ? 'badge ok'
      : result.state === 'error'
        ? 'badge err'
        : 'badge warn';

  const serverLabel = checking
    ? 'Checking...'
    : result.state === 'online'
      ? 'Responding'
      : result.state === 'error'
        ? 'Not responding / rejected'
        : 'Skipped';

  return (
    <main className="container">
      <header className="header">
        <h1>BioGrid — Connection</h1>
        <p className="subtitle">
          MVP PWA connectivity check (no business logic enabled yet).
        </p>
      </header>

      <section className="card" aria-label="Environment configuration status">
        <h2>Environment Variables</h2>
        <ul className="status-list">
          <li>
            <code>VITE_SUPABASE_URL</code>
            <span className={urlBadgeClass}>{urlLabel}</span>
          </li>
          <li>
            <code>VITE_SUPABASE_ANON_KEY</code>
            <span className={keyBadgeClass}>{keyLabel}</span>
          </li>
        </ul>
      </section>

      <section className="card" aria-label="Supabase server status">
        <div className="card-row">
          <h2>Supabase Server</h2>
          <span className={serverBadgeClass}>{serverLabel}</span>
        </div>
        <p className="detail">{checking ? 'Contacting server...' : result.detail}</p>
        <button
          type="button"
          className="btn"
          onClick={() => void runCheck()}
          disabled={checking || !envStatus.isConfigured}
        >
          {checking ? 'Checking...' : 'Re-check connection'}
        </button>
      </section>
    </main>
  );
}
