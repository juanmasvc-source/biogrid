import { afterEach, describe, expect, it, vi } from 'vitest';
import type { BinChange } from '../lib/outbox';
import { OFFLINE, UNCONFIRMED } from '../lib/requestErrors';
import { cancelRequest, requestPickup, sendBinChange } from './kitchenApi';

const { from, rpc } = vi.hoisted(() => ({ from: vi.fn(), rpc: vi.fn() }));
vi.mock('../lib/supabase', () => ({ supabase: { from, rpc } }));
afterEach(() => {
  vi.unstubAllGlobals();
  vi.clearAllMocks();
});

const change: BinChange = {
  kind: 'bin',
  id: 'c1',
  binId: 'b1',
  binLabel: 'A',
  fillLevel: 'p80_90',
  clean: true,
  baseVersion: '2027-01-02T12:00:00.123456+00:00',
  baseRequestId: null,
  savedAt: 1,
  attempted: true,
};

describe('sendBinChange', () => {
  it('sends the version exactly as it was read, with the id of the change', async () => {
    rpc.mockResolvedValue({ data: [{ outcome: 'saved', version: 'v1' }], error: null, status: 200 });
    await expect(sendBinChange(change)).resolves.toEqual({ kind: 'done', version: 'v1' });
    expect(rpc).toHaveBeenCalledWith('save_bin_state', {
      p_bin_id: 'b1',
      p_fill_level: 'p80_90',
      p_clean_confirmed: true,
      p_base_version: '2027-01-02T12:00:00.123456+00:00',
      p_base_request_id: null,
      p_change_id: 'c1',
    });
  });

  it('reports why it was not applied', async () => {
    rpc.mockResolvedValue({ data: [{ outcome: 'collected', version: null }], error: null, status: 200 });
    await expect(sendBinChange(change)).resolves.toEqual({ kind: 'failed', reason: 'collected' });
  });

  it('never sends a change without its base', async () => {
    await expect(sendBinChange({ ...change, baseVersion: null })).resolves.toEqual({
      kind: 'failed',
      reason: 'changed',
    });
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe('asking for a pickup is never kept for later', () => {
  it('without network nothing leaves the device, and it says so', async () => {
    vi.stubGlobal('navigator', { onLine: false });
    await expect(requestPickup('b1', 'u1')).resolves.toBe(OFFLINE);
    await expect(cancelRequest('r1')).resolves.toBe(OFFLINE);
    expect(OFFLINE).toContain('No se envió');
    expect(from).not.toHaveBeenCalled();
  });

  it('with a lost reply it does not claim to know', async () => {
    from.mockReturnValue({ insert: () => Promise.resolve({ error: { code: '' }, status: 0 }) });
    await expect(requestPickup('b1', 'u1')).resolves.toBe(UNCONFIRMED);
  });
});
