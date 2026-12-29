import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it, vi } from 'vitest';
import DiagnosticsCard, { DiagnosticsTable } from './DiagnosticsCard';

vi.mock('@capacitor/core', () => ({ registerPlugin: () => ({}) }));

const NOW = 1_000_000;
const counter = (count: number, ago = 0) => ({ count, lastAt: count ? NOW - ago : 0 });

it('shows each native counter, the reasons, and uploads without an answer', () => {
  const html = renderToStaticMarkup(
    <DiagnosticsTable
      now={NOW}
      data={{
        sharing: true,
        since: NOW - 600_000,
        hiddenMs: 590_000,
        shownAt: NOW - 5_000,
        ticks: counter(20, 12_000),
        fixes: counter(18, 12_000),
        noFix: counter(2, 300_000),
        started: counter(20, 11_000),
        succeeded: counter(18, 11_000),
        failed: counter(1, 90_000),
        skipped: counter(0),
        fixReasons: { location_off: 2 },
        sendCodes: { 'HTTP 404 PGRST202': 1 },
        slowestMs: 4_000,
        android: '14',
        webView: '1',
        batterySaver: false,
        batteryUnrestricted: true,
      }}
    />,
  );
  for (const text of [
    'Ticks del temporizador</th><td>20</td><td>hace 12 s',
    'Envíos exitosos</th><td>18</td>',
    'Omitidos: otro envío en curso</th><td>0</td><td>—',
    'Servicio de ubicación: activo',
    'GPS apagado ×2',
    'HTTP 404 PGRST202 ×1',
    'Envíos sin respuesta: 1',
  ]) {
    expect(html).toContain(text);
  }
});

it('has a reset button before Android answers', () => {
  expect(renderToStaticMarkup(<DiagnosticsCard />)).toContain('Reiniciar contadores');
});
