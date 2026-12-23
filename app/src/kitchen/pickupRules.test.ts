import { describe, expect, it } from 'vitest';
import { canRequestPickup, requestNotice } from './pickupRules';

const readyBin = {
  fill_level: 'p80_90',
  clean_confirmed: true,
  requestStatus: null,
} as const;

describe('requestNotice', () => {
  // Local time on purpose: the kitchen reads its own clock.
  const deadline = new Date(2026, 11, 23, 14, 5);
  const request = { dispatch_round: 1, pickup_deadline: null } as const;
  const before = deadline.getTime() - 60_000;

  it('tells the first search from a later one', () => {
    expect(requestNotice({ ...request, status: 'pending_offer' }, before).text).toBe(
      'Buscando recicladora',
    );
    expect(
      requestNotice({ ...request, status: 'pending_offer', dispatch_round: 2 }, before).text,
    ).toBe('Buscando otra recicladora');
  });

  it('shows until when the pickup is expected', () => {
    const accepted = {
      ...request,
      status: 'accepted',
      pickup_deadline: deadline.toISOString(),
    } as const;
    expect(requestNotice(accepted, before)).toEqual({
      text: 'Aceptada, recogen antes de las 14:05',
      tone: 'ok',
    });
    expect(requestNotice(accepted, deadline.getTime()).text).toBe('Buscando otra recicladora');
  });

  it.each([
    ['collected', 'Recogida'],
    ['cancelled', 'Cancelada'],
    ['expired', 'Sin recicladora disponible. Puedes volver a solicitar.'],
  ] as const)('keeps the closed status %s after several rounds', (status, text) => {
    expect(requestNotice({ ...request, status, dispatch_round: 3 }, before).text).toBe(text);
  });
});

describe('canRequestPickup', () => {
  it('allows a full, clean bin without requests', () => {
    expect(canRequestPickup(readyBin)).toBe(true);
  });

  it.each(['empty', 'p50', 'p75'] as const)('rejects fill level %s', (fill_level) => {
    expect(canRequestPickup({ ...readyBin, fill_level })).toBe(false);
  });

  it('rejects a bin that is not confirmed clean', () => {
    expect(canRequestPickup({ ...readyBin, clean_confirmed: false })).toBe(false);
  });

  it.each(['pending_offer', 'accepted'] as const)(
    'rejects a bin with an active request (%s)',
    (requestStatus) => {
      expect(canRequestPickup({ ...readyBin, requestStatus })).toBe(false);
    },
  );

  it.each(['collected', 'expired', 'cancelled', 'rejected_contaminated'] as const)(
    'allows a new request after a closed one (%s)',
    (requestStatus) => {
      expect(canRequestPickup({ ...readyBin, requestStatus })).toBe(true);
    },
  );
});
