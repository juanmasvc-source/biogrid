import { describe, expect, it, vi } from 'vitest';
import { collectBatch, sendLocation } from './recyclerApi';

const { from, rpc, upsert } = vi.hoisted(() => {
  const upsert = vi.fn().mockResolvedValue({ error: null });
  return { upsert, rpc: vi.fn(), from: vi.fn(() => ({ upsert })) };
});
vi.mock('../lib/supabase', () => ({ supabase: { from, rpc } }));

describe('sendLocation', () => {
  it('leaves the time to the server and writes longitude first', async () => {
    await expect(sendLocation('u1', { latitude: 0.002, longitude: 0.003 })).resolves.toBe(true);
    expect(from).toHaveBeenCalledWith('recycler_locations');
    expect(upsert).toHaveBeenCalledWith({
      user_id: 'u1',
      location: 'SRID=4326;POINT(0.003 0.002)',
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it('reports a rejected location', async () => {
    upsert.mockResolvedValueOnce({ error: { code: '42501' } });
    await expect(sendLocation('u1', { latitude: 0, longitude: 0 })).resolves.toBe(false);
  });
});

describe('collectBatch', () => {
  it('sends the text read as is and returns the new batch', async () => {
    rpc.mockResolvedValueOnce({ data: 'batch-1', error: null, status: 200 });
    await expect(collectBatch(' BG qr text ')).resolves.toEqual({ batchId: 'batch-1' });
    expect(rpc).toHaveBeenCalledWith('create_batch_from_qr', { p_qr_code: ' BG qr text ' });
  });

  it('turns a server rejection into a failure kind', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: 'P0002' }, status: 404 });
    await expect(collectBatch('x')).resolves.toEqual({ failure: 'no_match' });
  });

  it('reports a lost connection', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: '' }, status: 0 });
    await expect(collectBatch('x')).resolves.toEqual({ failure: 'offline' });
  });
});
