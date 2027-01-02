import { formatClockTime } from '../lib/clockTime';
import type { QrScan } from '../lib/outbox';

/** The code is stored on the device and waits for the server. */
export function PendingScanCard({
  scan,
  deadline,
  sending,
  onSendNow,
  onScanAgain,
}: {
  scan: QrScan;
  deadline: string;
  /** On its way for the first time. */
  sending: boolean;
  onSendNow: () => void;
  onScanAgain: () => void;
}) {
  if (sending) {
    return (
      <section className="card" aria-label="Recoger con QR" aria-busy>
        <p role="status">Registrando la recogida…</p>
      </section>
    );
  }
  return (
    <section className="card" aria-label="Recoger con QR">
      <h2>Código guardado, pendiente de enviar</h2>
      <p>
        Lo escaneaste a las {formatClockTime(new Date(scan.savedAt).toISOString())}. Todavía no
        está registrado: se enviará solo cuando vuelva la señal, con la aplicación abierta.
      </p>
      <p className="notice warn">
        Tiene que llegar antes de las {formatClockTime(deadline)}. Si llega después, no se
        registrará.
      </p>
      <div className="offer-actions">
        <button type="button" className="btn btn-block" onClick={onSendNow}>
          Enviar ahora
        </button>
        <button type="button" className="btn btn-block btn-outline" onClick={onScanAgain}>
          Escanear otro código
        </button>
      </div>
    </section>
  );
}
