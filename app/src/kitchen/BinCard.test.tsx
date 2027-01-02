import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';
import type { FillLevel, RequestStatus } from '../lib/database.types';
import { BinCard } from './BinCard';

vi.mock('../lib/supabase', () => ({ supabase: null }));

// No DOM environment in this project: the card is rendered to markup, so
// clicks are not covered here.
function render(
  status: RequestStatus,
  bin: { fill_level?: FillLevel; clean_confirmed?: boolean } = {},
) {
  return renderToStaticMarkup(
    <BinCard
      bin={{
        id: 'b1',
        label: 'Contenedor A',
        fill_level: 'p80_90',
        clean_confirmed: true,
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
      userId="u1"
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
