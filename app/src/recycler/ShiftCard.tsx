import { useState } from 'react';
import { isNativeApp } from '../lib/platform';
import type { PushStatus } from '../push/push';
import { canRetryLocation, shiftNotice } from './shiftRules';
import type { useShift } from './useShift';

export function ShiftCard({
  shift,
  push,
  onEndShift,
}: {
  shift: ReturnType<typeof useShift>;
  push: PushStatus | null;
  /** Ending a shift may need a question first (accepted pickup). */
  onEndShift: () => void;
}) {
  const { onShift, checking, shiftChange, busy, error, location } = shift;
  const { changeShift, retryLocation } = shift;
  const [explaining, setExplaining] = useState(false);
  const notice = shiftNotice(onShift, location, isNativeApp, push);

  return (
    <section className="card" aria-label="Turno" aria-busy={busy}>
      <button
        type="button"
        role="switch"
        className="switch"
        aria-checked={onShift}
        disabled={busy}
        onClick={() => {
          if (onShift) onEndShift();
          else setExplaining((open) => !open);
        }}
      >
        <span>Estoy en turno</span>
        <span className="switch-track" aria-hidden="true" />
      </button>

      {(onShift || explaining) && (
        <div className="privacy">
          <p>Usamos tu ubicación para ofrecerte recolecciones cercanas:</p>
          <ul>
            {isNativeApp ? (
              <>
                <li>
                  Solo mientras estás en turno, también con la app minimizada o la pantalla
                  apagada.
                </li>
                <li>Mientras se comparte verás una notificación.</li>
                <li>Si cierras la app desde las recientes, deja de compartirse.</li>
                <li>
                  Google entrega los avisos de ofertas a tu teléfono. No llevan direcciones,
                  nombres ni tu ubicación.
                </li>
                <li>Se guarda en servidores fuera del Ecuador (Estados Unidos).</li>
              </>
            ) : (
              <li>Solo mientras estás en turno y con la app abierta.</li>
            )}
            <li>Se borra cuando terminas tu turno.</li>
            <li>El turno se apaga si pasan 10 minutos sin recibir tu ubicación.</li>
            <li>Las cocinas y otras recicladoras no ven tu posición exacta.</li>
          </ul>
        </div>
      )}

      {!onShift && explaining && (
        <>
          <p>
            {isNativeApp
              ? 'Tu teléfono te pedirá permiso para la ubicación y las notificaciones.'
              : 'Tu navegador te pedirá permiso para usar la ubicación.'}
          </p>
          <div className="offer-actions">
            <button
              type="button"
              className="btn btn-block"
              disabled={busy}
              onClick={() => void changeShift(true).then(() => setExplaining(false))}
            >
              Empezar turno
            </button>
            <button
              type="button"
              className="btn btn-block btn-outline"
              disabled={busy}
              onClick={() => setExplaining(false)}
            >
              Ahora no
            </button>
          </div>
        </>
      )}

      <div role="status">
        {checking && <p className="notice neutral">Comprobando tu turno…</p>}
        {shiftChange && <p className={`notice ${shiftChange.tone}`}>{shiftChange.text}</p>}
        {notice && <p className={`notice ${notice.tone}`}>{notice.text}</p>}
      </div>
      {onShift && canRetryLocation(location) && (
        <button type="button" className="btn btn-block btn-outline" onClick={retryLocation}>
          Volver a intentar
        </button>
      )}
      {error && (
        <p role="alert" className="notice err">
          {error}
        </p>
      )}
    </section>
  );
}
