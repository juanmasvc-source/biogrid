import { useEffect, useState } from 'react';
import { serverNow } from '../lib/serverClock';
import { deadlineNotice } from './pickupDeadline';
import type { ActivePickup } from './recyclerApi';

const TICK_MS = 5_000;

interface PickupCardProps {
  pickup: ActivePickup;
  /** Another action on this pickup is being sent. */
  busy: boolean;
  /** Its code was scanned, so it can no longer be given up. */
  scanned?: boolean;
  onRelease: () => void;
}

export function PickupCard({ pickup, busy, scanned = false, onRelease }: PickupCardProps) {
  const { latitude, longitude } = pickup;
  const [now, setNow] = useState(serverNow);
  const [confirming, setConfirming] = useState(false);
  const deadline = deadlineNotice(pickup.pickup_deadline, now);

  useEffect(() => {
    const timer = window.setInterval(() => setNow(serverNow()), TICK_MS);
    return () => window.clearInterval(timer);
  }, []);

  function openMap() {
    // A plain link to the maps site or app: no embedded map and no API key.
    const url = `https://www.google.com/maps/search/?api=1&query=${latitude},${longitude}`;
    window.open(url, '_blank', 'noopener,noreferrer');
  }

  return (
    <section className="card" aria-label="Recolección aceptada" aria-busy={busy}>
      <h2>Recolección aceptada</h2>
      {/* Remounted per tone, so only the 30-minute warning is announced. */}
      <p
        key={deadline.tone}
        role={deadline.tone === 'neutral' ? undefined : 'alert'}
        className={`notice ${deadline.tone}`}
      >
        {deadline.text}
      </p>
      <dl className="facts">
        <dt>Contenedor</dt>
        <dd>{pickup.bin_label}</dd>
        <dt>Lugar</dt>
        <dd>{pickup.organization_name}</dd>
      </dl>
      {latitude === null || longitude === null ? (
        <p className="hint">Este contenedor no tiene una ubicación registrada.</p>
      ) : (
        <button type="button" className="btn btn-block" onClick={openMap}>
          Abrir en el mapa
        </button>
      )}

      <div className="offer-actions pickup-release" hidden={scanned}>
        {confirming ? (
          <>
            <p>¿Seguro? Buscaremos otra recicladora y no podrás recuperar esta recolección.</p>
            <button
              type="button"
              className="btn btn-block"
              disabled={busy}
              onClick={onRelease}
            >
              {busy ? 'Enviando…' : 'Sí, no puedo recoger'}
            </button>
            <button
              type="button"
              className="btn btn-block btn-outline"
              disabled={busy}
              onClick={() => setConfirming(false)}
            >
              Volver
            </button>
          </>
        ) : (
          <button
            type="button"
            className="btn btn-block btn-outline"
            disabled={busy}
            onClick={() => setConfirming(true)}
          >
            No puedo recoger
          </button>
        )}
      </div>
    </section>
  );
}
