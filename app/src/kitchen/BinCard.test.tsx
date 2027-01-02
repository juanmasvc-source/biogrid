import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';
import type { FillLevel, RequestStatus } from '../lib/database.types';
import type { BinChange } from '../lib/outbox';
import { BinCard } from './BinCard';

vi.mock('../lib/supabase', () => ({ supabase: null }));

// No DOM environment in this project: the card is rendered to markup, so
// clicks are not covered here.
function render(
  status: RequestStatus,
  bin: { fill_level?: FillLevel; clean_confirmed?: boolean } = {},
  extra: { change?: BinChange; sending?: boolean } = {},
) {
  return renderToStaticMarkup(
    <BinCard
      bin={{
        id: 'b1',
        label: 'Contenedor A',
        fill_level: 'p80_90',
        clean_confirmed: true,
        updated_at: 'v0',
        ...bin,
        request: {
          id: 'r1',
          status,
          created_at: new Date(2027, 0, 2, 14, 5).toISOString(),
          dispatch_round: 1,
          pickup_deadline: null,
          rejection_reason: null,
          rejection_note: null,
        },
      }}
      {...extra}
      userId="u1"
      onChange={vi.fn()}
      onChanged={vi.fn()}
    />,
  );
}
const ASK_AGAIN = /<button[^>]*>Volver a pedir<\/button>/;

describe('BinCard after nobody collected it', () => {
  it('says so and lets the kitchen ask again', () => {
    const html = render('expired');
    expect(html).toContain('Nadie pudo recoger el pedido de las 14:05.');
    expect(html).toContain('El equipo puede verlo.');
    expect(html.match(ASK_AGAIN)?.[0]).not.toContain('disabled');
  });

  it.each([{ fill_level: 'p75' }, { clean_confirmed: false }] as const)(
    'keeps the usual conditions (%o)',
    (bin) => {
      const html = render('expired', bin);
      expect(html.match(ASK_AGAIN)?.[0]).toContain('disabled');
      expect(html).toContain('marca 80-90 % y confirma que está limpio');
    },
  );

  it('uses the normal button in any other case', () => {
    expect(render('collected')).toContain('Solicitar recolección');
    expect(render('pending_offer')).not.toMatch(ASK_AGAIN);
  });
});

describe('BinCard with a change waiting to be sent', () => {
  const change: BinChange = {
    kind: 'bin',
    id: 'c1',
    binId: 'b1',
    binLabel: 'Contenedor A',
    fillLevel: 'p80_90',
    clean: true,
    baseVersion: 'v0',
    baseRequestId: 'r1',
    savedAt: 0,
    attempted: true,
  };
  const old = { fill_level: 'p50', clean_confirmed: false } as const;

  it('shows what the kitchen chose, marked as pending', () => {
    const html = render('collected', old, { change });
    expect(html).toMatch(/aria-pressed="true"[^>]*>80-90 %/);
    expect(html).toMatch(/type="checkbox"[^>]*checked=""/);
    expect(html).toContain('Pendiente de enviar.');
  });

  it('does not let the kitchen ask until the server has the change', () => {
    const html = render('collected', old, { change });
    expect(html).toMatch(/disabled=""[^>]*>Solicitar recolección/);
    expect(html).toContain('El pedido todavía no se ha enviado.');
  });

  it('only says that it is being sent during the first try', () => {
    const html = render('collected', old, { change, sending: true });
    expect(html).toContain('Enviando…');
    expect(html).not.toContain('Pendiente de enviar');
  });
});
