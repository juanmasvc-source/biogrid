import { describe, expect, it } from 'vitest';
import { canRequestPickup } from './pickupRules';

const readyBin = {
  fill_level: 'p80_90',
  clean_confirmed: true,
  requestStatus: null,
} as const;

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
