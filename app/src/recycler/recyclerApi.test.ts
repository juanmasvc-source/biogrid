import { afterEach, describe, expect, it, vi } from 'vitest';
import type { QrScan } from '../lib/outbox';
import { OFFLINE, UNCONFIRMED } from '../lib/requestErrors';
import {
  answerOffer,
  endShift,
  fetchRecyclerWork,
  rejectPickup,
  releasePickup,
  sendLocation,
  sendScan,
  syncShift,
} from './recyclerApi';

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
    upsert.mockResolvedValueOnce({ error: { code: '42501', message: '' }, status: 403 });
    await expect(sendLocation('u1', { latitude: 0, longitude: 0 })).resolves.toBe(false);
  });
});

/** Answers each RPC by name; unknown names fail the test. */
function answerRpcs(answers: Record<string, unknown>) {
  rpc.mockReset();
  rpc.mockImplementation((name: string) => {
    if (!(name in answers)) throw new Error(`unexpected rpc ${name}`);
    return Promise.resolve(answers[name]);
  });
}
const ok = (data: unknown) => ({ data, error: null, status: 200 });
const OFFER = { offer_id: 'o1', expires_at: '', approx_distance_m: 200, zone_label: 'Z' };

describe('fetchRecyclerWork', () => {
  it('asks for the waiting request only while there is an offer', async () => {
    answerRpcs({ get_my_pending_offer: ok([]), get_my_active_pickup: ok([]) });
    await expect(fetchRecyclerWork()).resolves.toEqual({
      offer: null,
      waiting: null,
      pickups: [],
    });

    const waiting = { approx_distance_m: 300, zone_label: 'W' };
    answerRpcs({
      get_my_pending_offer: ok([OFFER]),
      get_my_active_pickup: ok([]),
      get_my_waiting_notice: ok([waiting]),
      server_time: ok(new Date().toISOString()),
    });
    await expect(fetchRecyclerWork()).resolves.toEqual({ offer: OFFER, waiting, pickups: [] });
  });

  it('still shows the offer when the waiting notice fails', async () => {
    answerRpcs({
      get_my_pending_offer: ok([OFFER]),
      get_my_active_pickup: ok([]),
      get_my_waiting_notice: { data: null, error: { code: 'X' }, status: 500 },
      server_time: ok(new Date().toISOString()),
    });
    await expect(fetchRecyclerWork()).resolves.toMatchObject({ offer: OFFER, waiting: null });
  });

  it('is null when offers or pickups cannot be loaded', async () => {
    answerRpcs({
      get_my_pending_offer: ok([]),
      get_my_active_pickup: { data: null, error: { code: '' }, status: 0 },
    });
    await expect(fetchRecyclerWork()).resolves.toBeNull();
  });
});

describe('releasePickup', () => {
  it.each(['released', 'not_active'])('has nothing to report on %s', async (answer) => {
    answerRpcs({ release_pickup: ok(answer) });
    await expect(releasePickup('r1')).resolves.toBeNull();
    expect(rpc).toHaveBeenCalledWith('release_pickup', { p_request_id: 'r1' });
  });

  it.each([
    [0, UNCONFIRMED],
    [401, 'Tu sesión venció. Cierra sesión y vuelve a ingresar.'],
    [500, 'No pudimos liberar la recolección. Vuelve a intentar.'],
  ])('explains a failure with status %s', async (status, message) => {
    answerRpcs({ release_pickup: { data: null, error: { code: '' }, status } });
    await expect(releasePickup('r1')).resolves.toBe(message);
  });
});

describe('rejectPickup', () => {
  it('sends the reason and the note without spaces around it', async () => {
    answerRpcs({ reject_pickup: ok('rejected') });
    await expect(rejectPickup('r1', 'glass', ' vasos ')).resolves.toEqual({ rejected: true });
    expect(rpc).toHaveBeenCalledWith('reject_pickup', {
      p_request_id: 'r1',
      p_reason: 'glass',
      p_note: 'vasos',
    });
  });

  it('sends no note when it is blank', async () => {
    answerRpcs({ reject_pickup: ok('rejected') });
    await rejectPickup('r1', 'plastic', '  ');
    expect(rpc).toHaveBeenCalledWith('reject_pickup', expect.objectContaining({ p_note: null }));
  });

  it('tells when nothing was recorded', async () => {
    answerRpcs({ reject_pickup: ok('not_active') });
    await expect(rejectPickup('r1', 'metal', '')).resolves.toEqual({ rejected: false });
  });

  it.each([
    [0, UNCONFIRMED],
    [401, 'Tu sesión venció. Cierra sesión y vuelve a ingresar.'],
    [500, 'No pudimos registrar el rechazo. Vuelve a intentar.'],
  ])('explains a failure with status %s', async (status, error) => {
    answerRpcs({ reject_pickup: { data: null, error: { code: '' }, status } });
    await expect(rejectPickup('r1', 'other', '')).resolves.toEqual({ error });
  });
});

describe('sendScan', () => {
  const scan: QrScan = {
    kind: 'qr',
    id: 's1',
    requestId: 'r1',
    binLabel: 'A',
    qrText: ' BG qr text ',
    savedAt: 1,
    attempted: true,
  };

  it('sends the text read as is, with the pickup it was read for', async () => {
    answerRpcs({ collect_pickup: ok('collected') });
    await expect(sendScan(scan)).resolves.toEqual({ kind: 'done' });
    expect(rpc).toHaveBeenCalledWith('collect_pickup', {
      p_request_id: 'r1',
      p_qr_code: ' BG qr text ',
    });
  });

  it.each(['wrong_code', 'overdue', 'not_active'])('reports %s', async (reason) => {
    answerRpcs({ collect_pickup: ok(reason) });
    await expect(sendScan(scan)).resolves.toEqual({ kind: 'failed', reason });
  });

  it('keeps the code when the reply was lost', async () => {
    answerRpcs({ collect_pickup: { data: null, error: { code: '' }, status: 0 } });
    await expect(sendScan(scan)).resolves.toEqual({ kind: 'retry', cause: 'lost' });
  });
});

describe('without network', () => {
  afterEach(() => void vi.unstubAllGlobals());

  it('offers, releases and rejections are not sent, and say so', async () => {
    rpc.mockReset();
    vi.stubGlobal('navigator', { onLine: false });
    await expect(answerOffer('o1', 'accept')).resolves.toEqual({ error: OFFLINE });
    await expect(rejectPickup('r1', 'glass', '')).resolves.toEqual({ error: OFFLINE });
    await expect(releasePickup('r1')).resolves.toBe(OFFLINE);
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe('syncShift', () => {
  it('passes on what the server says, and whether the app is reopening', async () => {
    rpc.mockReset();
    rpc.mockResolvedValue(ok('closed_stale'));
    await expect(syncShift(true)).resolves.toBe('closed_stale');
    expect(rpc).toHaveBeenCalledWith('sync_shift', { p_reopening: true });
  });

  it('answers nothing when the server cannot be reached', async () => {
    rpc.mockReset();
    rpc.mockResolvedValue({ data: null, error: { message: 'offline' }, status: 0 });
    await expect(syncShift(false)).resolves.toBeNull();
  });
});

describe('endShift', () => {
  it.each([
    [null, true],
    [{ message: 'offline' }, false],
  ])('reports whether the server answered (%o)', async (error, done) => {
    const query = { eq: () => query, abortSignal: () => Promise.resolve({ error }) };
    from.mockReturnValueOnce({ update: () => query } as never);
    await expect(endShift('u1')).resolves.toBe(done);
  });
});
