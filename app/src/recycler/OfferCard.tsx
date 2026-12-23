import { useEffect, useState } from 'react';
import { serverNow } from '../lib/serverClock';
import { formatDistance, secondsLeft } from './offerRules';
import type { PendingOffer, WaitingNotice } from './recyclerApi';

interface OfferCardProps {
  offer: PendingOffer;
  waiting: WaitingNotice | null;
  busy: boolean;
  onAnswer: (action: 'accept' | 'decline') => void;
}

export function OfferCard({ offer, waiting, busy, onAnswer }: OfferCardProps) {
  const [seconds, setSeconds] = useState(() => secondsLeft(offer.expires_at, serverNow()));

  useEffect(() => {
    const timer = window.setInterval(
      () => setSeconds(secondsLeft(offer.expires_at, serverNow())),
      250,
    );
    return () => window.clearInterval(timer);
  }, [offer.expires_at]);

  return (
    <section className="card offer" aria-labelledby="offer-title" aria-busy={busy}>
      <div role="alert">
        <h2 id="offer-title">Nueva recolección</h2>
        <p className="offer-facts">
          <strong>{formatDistance(offer.approx_distance_m)}</strong>
          <span>Zona: {offer.zone_label ?? 'sin registrar'}</span>
        </p>
      </div>
      {/* role="timer" is not announced on every tick. */}
      <p className="countdown" role="timer">
        {seconds > 0 ? (
          <>
            <strong>{seconds}</strong> {seconds === 1 ? 'segundo' : 'segundos'} para responder
          </>
        ) : (
          'Se acabó el tiempo'
        )}
      </p>
      {/* Buttons stay enabled at zero: only the server decides if it expired. */}
      <div className="offer-actions">
        <button
          type="button"
          className="btn btn-block"
          disabled={busy}
          onClick={() => onAnswer('accept')}
        >
          Aceptar
        </button>
        <button
          type="button"
          className="btn btn-block btn-outline"
          disabled={busy}
          onClick={() => onAnswer('decline')}
        >
          Rechazar
        </button>
      </div>
      {waiting && (
        <p className="hint">
          Otra solicitud en espera · {formatDistance(waiting.approx_distance_m)} ·{' '}
          {waiting.zone_label ?? 'zona sin registrar'}
        </p>
      )}
    </section>
  );
}
