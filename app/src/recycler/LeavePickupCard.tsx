import { useEffect, useRef } from 'react';
import { formatClockTime } from '../lib/clockTime';
import type { LeaveAction, LeaveChoice } from './leaveShift';

/** Asked before ending the shift or signing out with an accepted pickup. */
export function LeavePickupCard({
  action,
  deadline,
  busy,
  error,
  onChoose,
  onCancel,
}: {
  action: LeaveAction;
  deadline: string;
  busy: boolean;
  error: string | null;
  onChoose: (choice: LeaveChoice) => void;
  onCancel: () => void;
}) {
  // The question appears at the top of the page, away from the button pressed.
  const title = useRef<HTMLHeadingElement>(null);
  useEffect(() => title.current?.focus(), []);

  return (
    <section className="card offer" aria-labelledby="leave-title" aria-busy={busy}>
      <h2 id="leave-title" ref={title} tabIndex={-1}>
        Tienes una recolección aceptada. ¿La mantienes o la liberas?
      </h2>
      <ul>
        <li>
          Si la mantienes, recógela antes de las {formatClockTime(deadline)}.{' '}
          {action === 'sign_out'
            ? 'Para registrar el código QR tendrás que volver a ingresar.'
            : 'Puedes registrar el código QR con el turno apagado.'}
        </li>
        <li>Si la liberas, buscaremos otra recicladora.</li>
      </ul>
      {error && (
        <p role="alert" className="notice err">
          {error}
        </p>
      )}
      <div className="offer-actions">
        <button
          type="button"
          className="btn btn-block"
          disabled={busy}
          onClick={() => onChoose('keep')}
        >
          Mantenerla
        </button>
        <button
          type="button"
          className="btn btn-block btn-outline"
          disabled={busy}
          onClick={() => onChoose('release')}
        >
          Liberarla
        </button>
        <button
          type="button"
          className="btn btn-block btn-outline"
          disabled={busy}
          onClick={onCancel}
        >
          {action === 'sign_out' ? 'No cerrar sesión' : 'Seguir en turno'}
        </button>
      </div>
    </section>
  );
}
