import { useId, useState } from 'react';
import type { FillLevel } from '../lib/database.types';
import type { BinChange } from '../lib/outbox';
import { UNCONFIRMED } from '../lib/requestErrors';
import { serverNow } from '../lib/serverClock';
import { cancelRequest, requestPickup, type KitchenBin } from './kitchenApi';
import {
  FILL_OPTIONS,
  canRequestPickup,
  isActiveRequest,
  requestNotice,
} from './pickupRules';

interface BinCardProps {
  bin: KitchenBin;
  /** Last change not confirmed by the server yet; the card shows it. */
  change?: BinChange;
  /** That change is on its way for the first time. */
  sending?: boolean;
  userId: string;
  onChange: (fillLevel: FillLevel, clean: boolean) => void;
  onChanged: () => Promise<void>;
}

export function BinCard({
  bin,
  change,
  sending = false,
  userId,
  onChange,
  onChanged,
}: BinCardProps) {
  const id = useId();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ text: string; request: string } | null>(null);

  const { request } = bin;
  const requestStatus = request?.status ?? null;
  const notice = request && requestNotice(request, serverNow());
  const active = isActiveRequest(requestStatus);
  const fillLevel = change?.fillLevel ?? bin.fill_level;
  const clean = change?.clean ?? bin.clean_confirmed;
  // Asking is never kept for later, and the server must know the bin first.
  const canRequest = !change && canRequestPickup({ ...bin, requestStatus });
  const requestKey = `${request?.id}:${requestStatus}`;
  // The list answered what the lost reply did not.
  const shownError =
    error && !(error.text === UNCONFIRMED && error.request !== requestKey) ? error.text : null;

  async function run(action: () => Promise<string | null>) {
    setBusy(true);
    setError(null);
    const message = await action();
    await onChanged();
    setError(message === null ? null : { text: message, request: requestKey });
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
            aria-pressed={fillLevel === option.value}
            disabled={busy || active}
            onClick={() => {
              if (option.value === fillLevel) return;
              // A confirmation only covers the contents at the time it was given.
              onChange(option.value, false);
            }}
          >
            {option.label}
          </button>
        ))}
      </div>

      <label className="check">
        <input
          type="checkbox"
          checked={clean}
          disabled={busy || active}
          onChange={(event) => onChange(fillLevel, event.target.checked)}
        />
        <span>
          Confirmo que el contenedor está limpio
          <small>Sin plástico, vidrio ni metal.</small>
        </span>
      </label>

      {change && (
        <p className={sending ? 'hint' : 'notice warn'}>
          {sending ? 'Enviando…' : 'Pendiente de enviar.'}
        </p>
      )}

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

      {shownError && (
        <p role="alert" className="notice err">
          {shownError}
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
              {change && fillLevel === 'p80_90' && clean
                ? 'Para solicitar, primero tienen que llegar los cambios de este contenedor. El pedido todavía no se ha enviado.'
                : 'Para solicitar, marca 80-90 % y confirma que está limpio.'}
            </p>
          )}
        </>
      )}
    </section>
  );
}
