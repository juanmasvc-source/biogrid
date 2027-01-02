import { renderToStaticMarkup } from 'react-dom/server';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { fetchUnattendedPickups } from './unattendedApi';
import { UnattendedPickups } from './UnattendedPickups';
import { attemptsLabel, formatRequestedAt } from './unattendedRules';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../lib/supabase', () => ({ supabase: { rpc } }));

const pickup = {
  request_id: 'r1',
  organization_name: 'FAKE Cocina Norte',
  bin_label: 'Contenedor A',
  requested_at: new Date().toISOString(),
  attempts: 2,
};

describe('fetchUnattendedPickups', () => {
  beforeEach(() => rpc.mockReset());

  it('reads the list through the plant function only', async () => {
    rpc.mockResolvedValueOnce({ data: [pickup], error: null });
    await expect(fetchUnattendedPickups()).resolves.toEqual([pickup]);
    expect(rpc).toHaveBeenCalledWith('get_unattended_pickups');
  });

  it('returns null, not an empty list, when it fails', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: '42501' } });
    await expect(fetchUnattendedPickups()).resolves.toBeNull();
  });
});

describe('labels', () => {
  // Local time on purpose: the team reads its own clock.
  const now = new Date(2027, 0, 2, 16, 0);

  it('shows the day only for earlier days', () => {
    expect(formatRequestedAt(new Date(2027, 0, 2, 14, 5).toISOString(), now)).toBe('14:05');
    expect(formatRequestedAt(new Date(2027, 0, 1, 23, 50).toISOString(), now)).toMatch(
      /^1 ene\.?, 23:50$/,
    );
  });

  it('counts attempts', () => {
    expect(attemptsLabel(1)).toBe('1 intento');
    expect(attemptsLabel(3)).toBe('3 intentos');
  });
});

describe('UnattendedPickups', () => {
  const render = (pickups: (typeof pickup)[] | null, failed = false) =>
    renderToStaticMarkup(<UnattendedPickups pickups={pickups} failed={failed} />);

  it('shows the kitchen, the bin, the time, and the attempts', () => {
    const html = render([pickup]);
    expect(html).toContain('FAKE Cocina Norte · Contenedor A');
    expect(html).toMatch(/Pedida: \d{2}:\d{2} · 2 intentos/);
  });

  it('tells an empty list from one that did not load', () => {
    expect(render([])).toContain('No hay recogidas sin atender.');
    expect(render(null)).toContain('Cargando');
    const failed = render(null, true);
    expect(failed).toContain('No pudimos actualizar');
    expect(failed).not.toContain('No hay recogidas');
  });

  it('keeps the last list when an update fails', () => {
    const html = render([pickup], true);
    expect(html).toContain('mostramos los últimos datos');
    expect(html).toContain('Contenedor A');
  });
});
