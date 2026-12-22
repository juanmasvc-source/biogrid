import { useState, type FormEvent } from 'react';
import type { PlantBatch } from './plantApi';
import { checkWeighing, confirmLabel, formatKg } from './weighingRules';

const TIME = new Intl.DateTimeFormat('es-EC', { hour: '2-digit', minute: '2-digit' });

/** Form for one arriving batch, with a confirmation step: weighing happens only once. */
export function BatchWeighCard({
  batch,
  busy,
  disabled,
  onWeigh,
}: {
  batch: PlantBatch;
  /** This batch is being sent. */
  busy: boolean;
  /** Another batch is being sent. */
  disabled: boolean;
  onWeigh: (grossKg: number, tareKg: number | null) => Promise<boolean>;
}) {
  const [gross, setGross] = useState('');
  const [tare, setTare] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);

  const check = checkWeighing(gross, tare);
  const locked = busy || disabled;

  function review(event: FormEvent) {
    event.preventDefault();
    if (!check.ok) {
      setError(check.error);
      return;
    }
    setError(null);
    setConfirming(true);
  }

  async function confirm() {
    if (!check.ok) return;
    const done = await onWeigh(check.grossKg, check.tareKg);
    if (!done) setConfirming(false);
  }

  const title = batch.bin_label ?? 'Contenedor sin etiqueta';
  const ids = { gross: `gross-${batch.id}`, tare: `tare-${batch.id}` };

  return (
    <section className="card" aria-label={`Lote de ${title}`} aria-busy={busy}>
      <h2>{title}</h2>
      <dl className="facts">
        <dt>Código QR</dt>
        <dd>{batch.qr_code}</dd>
        <dt>Recogido</dt>
        <dd>{TIME.format(new Date(batch.picked_up_at))}</dd>
      </dl>

      {!confirming ? (
        <form className="form" onSubmit={review} noValidate>
          <label htmlFor={ids.gross} className="field-label">
            Peso bruto (kg)
          </label>
          <input
            id={ids.gross}
            inputMode="decimal"
            autoComplete="off"
            value={gross}
            onChange={(event) => setGross(event.target.value)}
            disabled={locked}
          />
          <label htmlFor={ids.tare} className="field-label">
            Tara (kg, opcional)
          </label>
          <input
            id={ids.tare}
            inputMode="decimal"
            autoComplete="off"
            value={tare}
            onChange={(event) => setTare(event.target.value)}
            disabled={locked}
          />
          <p className="hint" aria-live="polite">
            {check.ok
              ? `Peso neto: ${formatKg(check.netKg)}${check.tareKg === null ? ' (sin tara)' : ''}`
              : 'Puedes usar coma o punto para los decimales.'}
          </p>
          {error && (
            <p role="alert" className="notice err">
              {error}
            </p>
          )}
          <button type="submit" className="btn btn-block" disabled={locked}>
            Revisar pesaje
          </button>
        </form>
      ) : (
        check.ok && (
          <div>
            <dl className="facts">
              <dt>Peso bruto</dt>
              <dd>{formatKg(check.grossKg)}</dd>
              <dt>Tara</dt>
              <dd>{check.tareKg === null ? 'Sin tara' : formatKg(check.tareKg)}</dd>
              <dt>Peso neto</dt>
              <dd>
                <strong>{formatKg(check.netKg)}</strong>
              </dd>
            </dl>
            <p className="hint">El pesaje no se puede repetir. Revisa los valores antes de confirmar.</p>
            <div className="offer-actions">
              <button
                type="button"
                className="btn btn-block"
                disabled={locked}
                onClick={() => void confirm()}
              >
                {busy ? 'Registrando…' : confirmLabel(check.netKg)}
              </button>
              <button
                type="button"
                className="btn btn-block btn-outline"
                disabled={locked}
                onClick={() => setConfirming(false)}
              >
                Corregir
              </button>
            </div>
          </div>
        )
      )}
    </section>
  );
}
