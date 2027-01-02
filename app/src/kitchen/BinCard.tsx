import { useId, useState } from 'react';
import { serverNow } from '../lib/serverClock';
import { cancelRequest, requestPickup, updateBin, type KitchenBin } from './kitchenApi';
import {
  FILL_OPTIONS,
  canRequestPickup,
  isActiveRequest,
  requestNotice,
} from './pickupRules';

interface BinCardProps {
  bin: KitchenBin;
  userId: string;
  onChanged: () => Promise<void>;
}

export function BinCard({ bin, userId, onChanged }: BinCardProps) {
  const id = useId();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const { request } = bin;
  const requestStatus = request?.status ?? null;
  const notice = request && requestNotice(request, serverNow());
  const active = isActiveRequest(requestStatus);
  const canRequest = canRequestPickup({ ...bin, requestStatus });

  async function run(action: () => Promise<string | null>) {
    setBusy(true);
    setError(null);
    const message = await action();
    await onChanged();
    setError(message);
    setBusy(false);
  }

  return (
    <section className="card" aria-labelledby={`${id}-title`} aria-busy={busy}>
      <h2 id={`${id}-title`}>{bin.label}</h2>

      <p id={`${id}-level`} className="field-label">
        ¿Qué tan lleno está?
      </p>
      <div className="fill-options" role="group" aria-labelledby={`${id}-level`}>
        {FILL_OPTIONS.map((option) => (
          <button
            key={option.value}
            type="button"
            className="fill-option"
            aria-pressed={bin.fill_level === option.value}
            disabled={busy || active}
            onClick={() => {
              if (option.value === bin.fill_level) return;
              // A confirmation only covers the contents at the time it was given.
              void run(() =>
                updateBin(bin.id, { fill_level: option.value, clean_confirmed: false }),
              );
            }}
          >
            {option.label}
          </button>
        ))}
      </div>

      <label className="check">
        <input
          type="checkbox"
          checked={bin.clean_confirmed}
          disabled={busy || active}
          onChange={(event) => {
            const clean_confirmed = event.target.checked;
            void run(() => updateBin(bin.id, { clean_confirmed }));
          }}
        />
        <span>
          Confirmo que el contenedor está limpio
          <small>Sin plástico, vidrio ni metal.</small>
        </span>
      </label>

      <div role="status">
        {notice && (
          <p className={`notice ${notice.tone}`}>
            <strong>{active ? 'Solicitud:' : 'Última solicitud:'}</strong>{' '}
            {notice.text}
            {request?.rejection_note && (
              <span className="notice-detail">Detalle: {request.rejection_note}</span>
            )}
          </p>
        )}
      </div>

      {error && (
        <p role="alert" className="notice err">
          {error}
        </p>
      )}

      {request?.status === 'pending_offer' && (
        <button
          type="button"
          className="btn btn-block btn-outline"
          disabled={busy}
          onClick={() => void run(() => cancelRequest(request.id))}
        >
          Cancelar solicitud
        </button>
      )}

      {!active && (
        <>
          <button
            type="button"
            className="btn btn-block"
            disabled={busy || !canRequest}
            aria-describedby={canRequest ? undefined : `${id}-hint`}
            onClick={() => void run(() => requestPickup(bin.id, userId))}
          >
            {requestStatus === 'expired' ? 'Volver a pedir' : 'Solicitar recolección'}
          </button>
          {!canRequest && (
            <p id={`${id}-hint`} className="hint">
              Para solicitar, marca 80-90 % y confirma que está limpio.
            </p>
          )}
        </>
      )}
    </section>
  );
}
