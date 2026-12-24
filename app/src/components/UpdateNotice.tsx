import { useEffect, useRef, useState } from 'react';
import { registerSW } from 'virtual:pwa-register';
import { watchForUpdates } from '../lib/appUpdate';

/** Reload anyway if the new version does not take control in this time. */
const RELOAD_FALLBACK_MS = 3000;

/**
 * Registers the service worker and offers a newly deployed version. The person
 * chooses when to reload, so an offer, a scan or a typed weight is not lost.
 * Until then the open page keeps its own cached files, QR decoder included.
 */
export function UpdateNotice() {
  const [available, setAvailable] = useState(false);
  const [busy, setBusy] = useState(false);
  const activate = useRef<(() => Promise<void>) | null>(null);

  useEffect(() => {
    let stop: (() => void) | null = null;
    let left = false;
    activate.current = registerSW({
      immediate: true,
      onNeedRefresh: () => setAvailable(true),
      onRegisteredSW: (_url, registration) => {
        if (registration && !left) stop = watchForUpdates(registration);
      },
    });
    return () => {
      left = true;
      stop?.();
    };
  }, []);

  function update() {
    setBusy(true);
    const reload = () => window.location.reload();
    navigator.serviceWorker.addEventListener('controllerchange', reload, { once: true });
    window.setTimeout(reload, RELOAD_FALLBACK_MS);
    void activate.current?.();
  }

  if (!available) return null;
  return (
    <div role="status" className="notice ok notice-bar update-notice">
      <span>Hay una versión nueva de la app.</span>
      <button type="button" className="btn" onClick={update} disabled={busy}>
        {busy ? 'Actualizando…' : 'Actualizar'}
      </button>
    </div>
  );
}
