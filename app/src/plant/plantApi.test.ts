import { describe, expect, it, vi } from 'vitest';
import { fetchPlantBatches, weighBatch } from './plantApi';

const { rpc, from, query } = vi.hoisted(() => {
  // A chainable stand-in for the query builder; the test sets what it resolves to.
  const query: Record<string, ReturnType<typeof vi.fn>> = {};
  for (const name of ['select', 'eq', 'gte', 'order']) query[name] = vi.fn(() => query);
  query.overrideTypes = vi.fn();
  return { query, rpc: vi.fn(), from: vi.fn(() => query) };
});
vi.mock('../lib/supabase', () => ({ supabase: { from, rpc } }));

describe('weighBatch', () => {
  it('sends gross and tare to receive_batch', async () => {
    rpc.mockResolvedValueOnce({ data: 'b1', error: null, status: 200 });
    await expect(weighBatch('b1', 12.3, 0.1)).resolves.toEqual({ ok: true });
    expect(rpc).toHaveBeenCalledWith('receive_batch', {
      p_batch_id: 'b1',
      p_weight_kg: 12.3,
      p_tare_kg: 0.1,
    });
  });

  it('sends no tare as null', async () => {
    rpc.mockResolvedValueOnce({ data: 'b1', error: null, status: 200 });
    await weighBatch('b1', 20, null);
    expect(rpc).toHaveBeenLastCalledWith('receive_batch', {
      p_batch_id: 'b1',
      p_weight_kg: 20,
      p_tare_kg: null,
    });
  });

  it('is not sent without network', async () => {
    rpc.mockClear();
    vi.stubGlobal('navigator', { onLine: false });
    await expect(weighBatch('b1', 1, null)).resolves.toEqual({ failure: 'offline' });
    expect(rpc).not.toHaveBeenCalled();
    vi.unstubAllGlobals();
  });

  it('reports an already weighed batch', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: '55000' }, status: 400 });
    await expect(weighBatch('b1', 1, null)).resolves.toEqual({ failure: 'already_weighed' });
  });
});

describe('fetchPlantBatches', () => {
  const row = {
    id: 'b1',
    qr_code: 'QR-1',
    picked_up_at: '2026-12-22T15:00:00Z',
    arrived_at: null,
    weight_kg: null,
    tare_kg: null,
    pickup_requests: { bins: { label: 'Contenedor A' } },
  };

  it('reads arriving and weighed-today batches and flattens the bin label', async () => {
    query.overrideTypes
      .mockResolvedValueOnce({ data: [row], error: null })
      .mockResolvedValueOnce({ data: [{ ...row, pickup_requests: null }], error: null });
    const result = await fetchPlantBatches('2026-12-22T05:00:00.000Z');
    expect(result?.arriving[0]).toMatchObject({ id: 'b1', bin_label: 'Contenedor A' });
    expect(result?.arriving[0]).not.toHaveProperty('pickup_requests');
    expect(result?.weighedToday[0].bin_label).toBeNull();
    expect(query.eq).toHaveBeenCalledWith('status', 'in_transit');
    expect(query.gte).toHaveBeenCalledWith('arrived_at', '2026-12-22T05:00:00.000Z');
  });

  it('returns null when a query fails', async () => {
    query.overrideTypes
      .mockResolvedValueOnce({ data: null, error: { code: '42501' } })
      .mockResolvedValueOnce({ data: [], error: null });
    await expect(fetchPlantBatches('x')).resolves.toBeNull();
  });
});
