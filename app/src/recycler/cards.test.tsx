import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';
import { LeavePickupCard } from './LeavePickupCard';
import { OfferCard } from './OfferCard';
import { PickupCard } from './PickupCard';
import { RejectPickupCard } from './RejectPickupCard';

// No DOM environment in this project (see RouteGuard.test.tsx): the cards are
// rendered to markup, so clicks are not covered here.
const inMinutes = (minutes: number) => new Date(Date.now() + minutes * 60_000).toISOString();
const offer = {
  offer_id: 'o1',
  expires_at: inMinutes(0.5),
  approx_distance_m: 200,
  zone_label: 'Norte',
};

describe('OfferCard', () => {
  const render = (waiting: { approx_distance_m: number; zone_label: string | null } | null) =>
    renderToStaticMarkup(
      <OfferCard offer={offer} waiting={waiting} busy={false} onAnswer={vi.fn()} />,
    );

  it('tells about another waiting request', () => {
    expect(render({ approx_distance_m: 300, zone_label: 'Sur' })).toContain(
      'Otra solicitud en espera · A unos 300 m · Sur',
    );
    expect(render({ approx_distance_m: 0, zone_label: null })).toContain('zona sin registrar');
  });

  it('says nothing when no request is waiting', () => {
    expect(render(null)).not.toContain('en espera');
  });
});

describe('PickupCard', () => {
  const render = (minutesLeft: number) =>
    renderToStaticMarkup(
      <PickupCard
        pickup={{
          request_id: 'r1',
          pickup_deadline: inMinutes(minutesLeft),
          bin_label: 'B1',
          organization_name: 'K',
          latitude: 0,
          longitude: 0,
        }}
        busy={false}
        onRelease={vi.fn()}
      />,
    );

  it('shows the time limit and the way out', () => {
    const html = render(100);
    expect(html).toContain('Recoge antes de las');
    expect(html).toContain('No puedo recoger');
    expect(html).not.toContain('role="alert"');
  });

  it('announces the last 30 minutes', () => {
    const html = render(20);
    expect(html).toContain('role="alert"');
    expect(html).toContain('Te quedan 20 minutos');
  });
});

describe('RejectPickupCard', () => {
  const render = (step?: 'form' | 'confirm') =>
    renderToStaticMarkup(
      <RejectPickupCard
        busy={false}
        onReject={vi.fn()}
        initialStep={step}
        initialReason={step === 'confirm' ? 'glass' : undefined}
      />,
    );

  it('starts with one button and no form', () => {
    const html = render();
    expect(html).toContain('Rechazar por contaminación');
    expect(html).not.toContain('<form');
  });

  it('asks for a reason and warns against personal data', () => {
    const html = render('form');
    expect(html.match(/type="radio"/g)).toHaveLength(4);
    expect(html).toContain('sin nombres, teléfonos ni direcciones');
    expect(html).toContain('maxLength="140"');
    // No reason chosen yet.
    expect(html).toMatch(/<button type="submit"[^>]* disabled=""/);
  });

  it('asks to confirm and shows the reason', () => {
    const html = render('confirm');
    expect(html).toContain('Vidrio');
    expect(html).toContain('No se puede deshacer');
    expect(html).toContain('Sí, rechazar');
  });
});

describe('LeavePickupCard', () => {
  const render = (action: 'end_shift' | 'sign_out') =>
    renderToStaticMarkup(
      <LeavePickupCard
        action={action}
        deadline={inMinutes(60)}
        busy={false}
        error={null}
        onChoose={vi.fn()}
        onCancel={vi.fn()}
      />,
    );

  it('asks whether to keep or release the pickup', () => {
    const html = render('end_shift');
    expect(html).toContain('¿La mantienes o la liberas?');
    expect(html).toContain('con el turno apagado');
    expect(html).toContain('Seguir en turno');
  });

  it('explains that signing out needs a new sign-in to scan', () => {
    const html = render('sign_out');
    expect(html).toContain('volver a ingresar');
    expect(html).toContain('No cerrar sesión');
  });
});
