import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';
import type { OutboxEntry, OutboxState, SendFailure } from '../lib/outbox';
import { failureText } from '../lib/outboxText';
import { PendingScanCard } from '../recycler/PendingScanCard';
import { OutboxNotice } from './OutboxNotice';
import { SignOutWarning } from './SignOutWarning';

// No DOM environment in this project: rendered to markup, so clicks are not covered.
const savedAt = new Date(2027, 0, 2, 14, 5).getTime();
const bin: OutboxEntry = {
  kind: 'bin',
  id: 'c1',
  binId: 'b1',
  binLabel: 'Contenedor A',
  fillLevel: 'p80_90',
  clean: true,
  baseVersion: 'v0',
  baseRequestId: null,
  savedAt,
  attempted: true,
};
const qr = {
  kind: 'qr' as const,
  id: 's1',
  requestId: 'r1',
  binLabel: 'Contenedor B',
  qrText: 'SECRET-TEXT',
  savedAt,
  attempted: true,
};

const render = (state: Partial<OutboxState>) =>
  renderToStaticMarkup(
    <OutboxNotice
      entries={[]}
      sendingId={null}
      firstTry={false}
      needsSession={false}
      durable
      {...state}
      onDismiss={vi.fn()}
    />,
  );

describe('OutboxNotice', () => {
  it('says nothing when nothing waits', () => {
    expect(render({})).toBe('<div role="status"></div>');
  });

  it('lists what is pending and when it will be sent', () => {
    const html = render({ entries: [bin, qr] });
    expect(html).toContain('Pendiente de enviar');
    expect(html).toContain('Contenedor A: 80-90 %, limpio confirmado (14:05)');
    expect(html).toContain('Contenedor B: código QR de la recogida (14:05)');
    expect(html).toContain('Se enviará solo cuando vuelva la señal');
    expect(html).not.toContain('SECRET-TEXT');
  });

  it('does not call the first try delayed, but a retry stays on screen', () => {
    expect(render({ entries: [bin], sendingId: 'c1', firstTry: true })).not.toContain('Pendiente');
    expect(render({ entries: [bin], sendingId: 'c1', firstTry: false })).toContain('Pendiente');
  });

  it('asks to sign in again, and warns when nothing could be stored', () => {
    expect(render({ entries: [bin], needsSession: true })).toContain('Tu sesión venció');
    expect(render({ entries: [bin], durable: false })).toContain('no cierres la aplicación');
  });

  it('shows what failed and why until it is read', () => {
    const html = render({ entries: [{ ...bin, failure: 'collected' }] });
    expect(html).toContain('role="alert"');
    expect(html).toContain('el contenedor ya fue recogido');
    expect(html).toContain('Entendido');
    expect(html).not.toContain('Pendiente');
  });
});

describe('failureText', () => {
  it('tells every reason apart, and survives an unknown one', () => {
    const reasons: SendFailure[] = [
      'request_active', 'collected', 'rejected', 'changed',
      'wrong_code', 'overdue', 'not_active', 'refused',
    ];
    expect(new Set(reasons.map(failureText)).size).toBe(reasons.length);
    expect(failureText('overdue')).toContain('después del plazo');
    expect(failureText('new one' as SendFailure)).toBe(failureText('refused'));
  });
});

describe('PendingScanCard', () => {
  const card = (sending: boolean) =>
    renderToStaticMarkup(
      <PendingScanCard
        scan={qr}
        deadline={new Date(2027, 0, 2, 16, 0).toISOString()}
        sending={sending}
        onSendNow={vi.fn()}
        onScanAgain={vi.fn()}
      />,
    );

  it('says that it is not registered yet and until when it counts', () => {
    const html = card(false);
    expect(html).toContain('pendiente de enviar');
    expect(html).toContain('Todavía no está registrado');
    expect(html).toContain('antes de las 16:00');
    expect(html).toContain('Escanear otro código');
  });

  it('only says that it is being registered during the first try', () => {
    expect(card(true)).toContain('Registrando la recogida');
    expect(card(true)).not.toContain('pendiente');
  });
});

describe('SignOutWarning', () => {
  it('counts what is pending and says what happens to it', () => {
    const html = (count: number) =>
      renderToStaticMarkup(
        <SignOutWarning count={count} busy={false} onSignOut={vi.fn()} onCancel={vi.fn()} />,
      );
    expect(html(1)).toContain('Tienes 1 envío pendiente.');
    expect(html(2)).toContain('Tienes 2 envíos pendientes.');
    expect(html(1)).toContain('hasta que vuelvas a ingresar con tu cuenta');
  });
});
