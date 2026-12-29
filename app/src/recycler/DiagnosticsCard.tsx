/** TEMPORARY (ADR-0007), Android app only. See `backgroundDiagnostics.ts`. */
import { useCallback, useEffect, useState } from 'react';
import {
  readDiagnostics,
  resetDiagnostics,
  watchHidden,
  type Counter,
  type JsDiagnostics,
} from './backgroundDiagnostics';
import { Heartbeat, type NativeDiagnostics } from './shiftHeartbeat';

const NATIVE_REASONS: Record<string, string> = {
  denied: 'sin permiso',
  location_off: 'GPS apagado',
  no_position: 'Android no dio posición',
};

function duration(ms: number): string {
  const seconds = Math.max(0, Math.round(ms / 1000));
  return seconds < 120 ? `${seconds} s` : `${Math.floor(seconds / 60)} min ${seconds % 60} s`;
}

const reasons = (counts: Record<string, number>, names: Record<string, string> = {}) =>
  Object.entries(counts)
    .map(([code, count]) => `${names[code] ?? code} ×${count}`)
    .join(', ');

export default function DiagnosticsCard() {
  const [js, setJs] = useState<JsDiagnostics>(readDiagnostics);
  const [native, setNative] = useState<NativeDiagnostics | null>(null);
  const [now, setNow] = useState(() => Date.now());

  const refresh = useCallback(async () => {
    setJs(readDiagnostics());
    setNow(Date.now());
    setNative(await Heartbeat.diagnostics().catch(() => null));
  }, []);

  useEffect(() => {
    const stopWatching = watchHidden();
    const refreshVisible = () => {
      if (document.visibilityState === 'visible') void refresh();
    };
    refreshVisible();
    const timer = window.setInterval(refreshVisible, 2_000);
    return () => {
      stopWatching();
      window.clearInterval(timer);
    };
  }, [refresh]);

  async function reset() {
    resetDiagnostics();
    await Heartbeat.resetDiagnostics().catch(() => {});
    await refresh();
  }

  const row = (label: string, count: number, lastAt: number | null) => (
    <tr key={label}>
      <th scope="row">{label}</th>
      <td>{count}</td>
      <td>{lastAt ? `hace ${duration(now - lastAt)}` : '—'}</td>
    </tr>
  );
  const jsRow = (label: string, { count, lastAt }: Counter) => row(label, count, lastAt);
  const pending = js.started.count - js.succeeded.count - js.failed.count;

  return (
    <section className="card diagnostics" aria-label="Diagnóstico temporal">
      <h2>Diagnóstico (temporal)</h2>
      <p className="hint">Cuenta solo lo que pasa con la app oculta. No muestra ubicaciones.</p>
      <table>
        <thead>
          <tr>
            <th scope="col">Android (nativo)</th>
            <th scope="col">Veces</th>
            <th scope="col">Último</th>
          </tr>
        </thead>
        <tbody>
          {native ? (
            <>
              {row('Ticks del temporizador', native.ticks, native.lastTickAt)}
              {row('Posiciones obtenidas', native.fixes, native.lastFixAt)}
              {row(
                'Fallos',
                Object.values(native.failures).reduce((sum, count) => sum + count, 0),
                native.lastFailureAt,
              )}
            </>
          ) : (
            <tr>
              <td colSpan={3}>Sin respuesta de Android</td>
            </tr>
          )}
        </tbody>
        <thead>
          <tr>
            <th scope="col">JavaScript</th>
            <th scope="col">Veces</th>
            <th scope="col">Último</th>
          </tr>
        </thead>
        <tbody>
          {jsRow('Reloj propio de la pantalla', js.clock)}
          {jsRow('Eventos del temporizador, a tiempo', js.beat)}
          {jsRow('Eventos del temporizador, tarde', js.beatLate)}
          {jsRow('Eventos del plugin, a tiempo', js.plugin)}
          {jsRow('Eventos del plugin, tarde', js.pluginLate)}
          {jsRow('Envíos iniciados', js.started)}
          {jsRow('Envíos exitosos', js.succeeded)}
          {jsRow('Envíos fallidos', js.failed)}
          {jsRow('Omitidos: otro envío en curso', js.skippedBusy)}
          {jsRow('Omitidos: enviado hace menos de 25 s', js.skippedRecent)}
        </tbody>
      </table>
      <ul className="hint">
        {native && Object.keys(native.failures).length > 0 && (
          <li>Fallos de Android: {reasons(native.failures, NATIVE_REASONS)}</li>
        )}
        {js.failed.count > 0 && <li>Códigos de envío: {reasons(js.codes)}</li>}
        {pending > 0 && <li>Envíos sin respuesta: {pending}</li>}
        {js.slowestMs > 0 && <li>Envío más lento: {duration(js.slowestMs)}</li>}
        {native && (
          <>
            <li>
              App oculta: {duration(native.hiddenMs)} en total
              {native.hiddenMs > 0 && `; volvió hace ${duration(now - native.shownAt)}`}
            </li>
            <li>
              Contando desde hace {duration(now - native.since)} (Android) y{' '}
              {duration(now - js.since)} (JavaScript)
            </li>
            <li>
              Android {native.android}, WebView {native.webView}, ahorro de batería{' '}
              {native.batterySaver ? 'activado' : 'desactivado'}, batería{' '}
              {native.batteryUnrestricted ? 'sin restricciones' : 'optimizada'}
            </li>
          </>
        )}
      </ul>
      <button type="button" className="btn btn-block btn-outline" onClick={() => void reset()}>
        Reiniciar contadores
      </button>
    </section>
  );
}
