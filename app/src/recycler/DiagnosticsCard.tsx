/** TEMPORARY (ADR-0007), Android app only. Counted by `ShiftDiagnostics.java`. */
import { useCallback, useEffect, useState } from 'react';
import { ShiftLocation, type Counter, type NativeDiagnostics } from './shiftLocation';

const REASONS: Record<string, string> = {
  denied: 'sin permiso',
  location_off: 'GPS apagado',
  no_position: 'Android no dio posición',
  invalid: 'posición rechazada',
};

function duration(ms: number): string {
  const seconds = Math.max(0, Math.round(ms / 1000));
  return seconds < 120 ? `${seconds} s` : `${Math.floor(seconds / 60)} min ${seconds % 60} s`;
}

const reasons = (counts: Record<string, number>) =>
  Object.entries(counts)
    .map(([code, count]) => `${REASONS[code] ?? code} ×${count}`)
    .join(', ');

export function DiagnosticsTable({ data, now }: { data: NativeDiagnostics; now: number }) {
  const row = (label: string, { count, lastAt }: Counter) => (
    <tr>
      <th scope="row">{label}</th>
      <td>{count}</td>
      <td>{lastAt ? `hace ${duration(now - lastAt)}` : '—'}</td>
    </tr>
  );
  const pending = data.started.count - data.succeeded.count - data.failed.count;

  return (
    <>
      <table>
        <thead>
          <tr>
            <th scope="col">Con la app oculta</th>
            <th scope="col">Veces</th>
            <th scope="col">Último</th>
          </tr>
        </thead>
        <tbody>
          {row('Ticks del temporizador', data.ticks)}
          {row('Posiciones obtenidas', data.fixes)}
          {row('Sin posición', data.noFix)}
          {row('Envíos iniciados', data.started)}
          {row('Envíos exitosos', data.succeeded)}
          {row('Envíos fallidos', data.failed)}
          {row('Omitidos: otro envío en curso', data.skipped)}
        </tbody>
      </table>
      <ul className="hint">
        <li>Servicio de ubicación: {data.sharing ? 'activo' : 'detenido'}</li>
        {data.noFix.count > 0 && <li>Sin posición por: {reasons(data.fixReasons)}</li>}
        {data.failed.count > 0 && <li>Códigos de envío: {reasons(data.sendCodes)}</li>}
        {pending > 0 && <li>Envíos sin respuesta: {pending}</li>}
        {data.slowestMs > 0 && <li>Envío más lento: {duration(data.slowestMs)}</li>}
        <li>
          App oculta: {duration(data.hiddenMs)} en total
          {data.shownAt > 0 && `; volvió hace ${duration(now - data.shownAt)}`}
        </li>
        <li>Contando desde hace {duration(now - data.since)}</li>
        <li>
          Android {data.android}, WebView {data.webView}, ahorro de batería{' '}
          {data.batterySaver ? 'activado' : 'desactivado'}, batería{' '}
          {data.batteryUnrestricted ? 'sin restricciones' : 'optimizada'}
        </li>
      </ul>
    </>
  );
}

export default function DiagnosticsCard() {
  const [data, setData] = useState<NativeDiagnostics | null>(null);
  const [now, setNow] = useState(() => Date.now());

  const refresh = useCallback(async () => {
    const next = await ShiftLocation.diagnostics().catch(() => null);
    setNow(Date.now());
    setData(next);
  }, []);

  useEffect(() => {
    const refreshVisible = () => {
      if (document.visibilityState === 'visible') void refresh();
    };
    refreshVisible();
    const timer = window.setInterval(refreshVisible, 2_000);
    return () => window.clearInterval(timer);
  }, [refresh]);

  async function reset() {
    await ShiftLocation.resetDiagnostics().catch(() => {});
    await refresh();
  }

  return (
    <section className="card diagnostics" aria-label="Diagnóstico temporal">
      <h2>Diagnóstico (temporal)</h2>
      <p className="hint">
        Cuenta solo lo que hace Android con la app oculta. No muestra ubicaciones.
      </p>
      {data ? <DiagnosticsTable data={data} now={now} /> : <p>Sin respuesta de Android</p>}
      <button type="button" className="btn btn-block btn-outline" onClick={() => void reset()}>
        Reiniciar contadores
      </button>
    </section>
  );
}
