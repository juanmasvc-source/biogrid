import { describe, expect, it, vi } from 'vitest';
import { sendLocation } from './recyclerApi';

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
