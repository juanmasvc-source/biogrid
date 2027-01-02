import { isPending, type OutboxState } from '../lib/outbox';
import { entryText, failureText } from '../lib/outboxText';

/** What is waiting to be sent, and what the server did not apply and why. */
export function OutboxNotice({
  entries,
  sendingId,
  firstTry,
  needsSession,
  durable,
  onDismiss,
}: OutboxState & { onDismiss: (id: string) => void }) {
  // One that is leaving for the first time is not "pending" for the user yet.
  const pending = entries.filter(
    (entry) => isPending(entry) && !(firstTry && entry.id === sendingId),
  );
  const failed = entries.filter((entry) => !isPending(entry));

  return (
    <>
      <div role="status">
        {pending.length > 0 && (
          <div className="notice warn">
            <strong>Pendiente de enviar</strong>
            <ul className="outbox-list">
              {pending.map((entry) => (
                <li key={entry.id}>{entryText(entry)}</li>
              ))}
            </ul>
            <p>
              {needsSession
                ? 'Tu sesión venció. Cierra sesión y vuelve a ingresar con la misma cuenta para enviarlo.'
                : 'Se enviará solo cuando vuelva la señal, con la aplicación abierta.'}
            </p>
            {!durable && (
              <p>
                <strong>No pudimos guardarlo en este equipo: no cierres la aplicación.</strong>
              </p>
            )}
          </div>
        )}
      </div>
      {failed.map((entry) => (
        <div key={entry.id} role="alert" className="notice err">
          <p>
            <strong>{entryText(entry)}</strong>
          </p>
          <p>{entry.failure && failureText(entry.failure)}</p>
          <button type="button" className="btn btn-outline" onClick={() => onDismiss(entry.id)}>
            Entendido
          </button>
        </div>
      ))}
    </>
  );
}
