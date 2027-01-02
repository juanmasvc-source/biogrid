import { useEffect, useRef, useState, type FormEvent } from 'react';
import {
  CONTAMINATION_REASONS,
  contaminationReason,
  MAX_NOTE_LENGTH,
} from '../lib/contamination';
import type { ContaminationReason } from '../lib/database.types';

type Step = 'closed' | 'form' | 'confirm';

interface RejectPickupCardProps {
  /** Another action on this pickup is being sent. */
  busy: boolean;
  onReject: (reason: ContaminationReason, note: string) => void;
  /** Only for tests: there is no DOM here to click through the steps. */
  initialStep?: Step;
  initialReason?: ContaminationReason;
}

/** Visual check at pickup: closes the pickup without a batch (GAP-003). */
export function RejectPickupCard({
  busy,
  onReject,
  initialStep = 'closed',
  initialReason,
}: RejectPickupCardProps) {
  const [step, setStep] = useState<Step>(initialStep);
  const [reason, setReason] = useState<ContaminationReason | null>(initialReason ?? null);
  const [note, setNote] = useState('');

  // Each step replaces the button pressed, so the focus moves with it.
  const title = useRef<HTMLHeadingElement>(null);
  const firstStep = useRef(step);
  useEffect(() => {
    if (step !== firstStep.current) title.current?.focus();
    firstStep.current = step;
  }, [step]);

  function onContinue(event: FormEvent) {
    event.preventDefault();
    if (reason) setStep('confirm');
  }

  return (
    <section className="card" aria-labelledby="reject-title" aria-busy={busy}>
      <h2 id="reject-title" ref={title} tabIndex={-1}>
        {step === 'confirm' ? '¿Rechazar esta recolección?' : '¿El contenedor está contaminado?'}
      </h2>

      {step === 'closed' && (
        <>
          <p>Revísalo antes de registrar el código QR. No debe tener plástico, vidrio ni metal.</p>
          <button
            type="button"
            className="btn btn-block btn-outline"
            disabled={busy}
            onClick={() => setStep('form')}
          >
            Rechazar por contaminación
          </button>
        </>
      )}

      {step === 'form' && (
        <form className="form" onSubmit={onContinue}>
          <fieldset className="reasons">
            <legend className="field-label">¿Qué encontraste? Elige lo principal</legend>
            {CONTAMINATION_REASONS.map(({ value, label }) => (
              <label key={value} className="check">
                <input
                  type="radio"
                  name="reject-reason"
                  value={value}
                  checked={reason === value}
                  onChange={() => setReason(value)}
                />
                <span>{label}</span>
              </label>
            ))}
          </fieldset>
          <label htmlFor="reject-note">Detalle del material (opcional)</label>
          <input
            id="reject-note"
            value={note}
            maxLength={MAX_NOTE_LENGTH}
            placeholder="Ejemplo: fundas y vasos desechables"
            aria-describedby="reject-note-hint"
            autoComplete="off"
            onChange={(event) => setNote(event.target.value)}
          />
          <p id="reject-note-hint" className="hint">
            La cocina lo leerá. Describe solo el material, sin nombres, teléfonos ni direcciones.
          </p>
          <button type="submit" className="btn btn-block" disabled={!reason}>
            Continuar
          </button>
          <button
            type="button"
            className="btn btn-block btn-outline"
            onClick={() => setStep('closed')}
          >
            Volver
          </button>
        </form>
      )}

      {step === 'confirm' && reason && (
        <>
          <dl className="facts">
            <dt>Motivo</dt>
            <dd>{contaminationReason(reason)?.label}</dd>
            {note.trim() && (
              <>
                <dt>Detalle</dt>
                <dd>{note.trim()}</dd>
              </>
            )}
          </dl>
          <p>
            No te lleves el contenedor. La cocina verá el motivo y tendrá que corregirlo. No se
            puede deshacer.
          </p>
          <div className="offer-actions">
            <button
              type="button"
              className="btn btn-block"
              disabled={busy}
              onClick={() => onReject(reason, note)}
            >
              {busy ? 'Enviando…' : 'Sí, rechazar'}
            </button>
            <button
              type="button"
              className="btn btn-block btn-outline"
              disabled={busy}
              onClick={() => setStep('form')}
            >
              Volver
            </button>
          </div>
        </>
      )}
    </section>
  );
}
