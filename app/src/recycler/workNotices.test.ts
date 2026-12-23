import { describe, expect, it } from 'vitest';
import { ANSWER_NOTICE, CLOSED_NOTICE } from './offerRules';
import type { RecyclerWork } from './recyclerApi';
import {
  answerNotice,
  changeNotice,
  PICKUP_GONE_NOTICE,
  PICKUP_OVERDUE_NOTICE,
} from './workNotices';

const DEADLINE = '2026-12-23T14:00:00.000Z';
const BEFORE = Date.parse(DEADLINE) - 1;
const idle: RecyclerWork = { offer: null, waiting: null, pickups: [] };
const withOffer = (offer_id: string): RecyclerWork => ({
  ...idle,
  offer: { offer_id, expires_at: '', approx_distance_m: 100, zone_label: null },
});
const withPickup: RecyclerWork = {
  ...idle,
  pickups: [
    {
      request_id: 'r1',
      pickup_deadline: DEADLINE,
      bin_label: 'B',
      organization_name: 'K',
      latitude: 0,
      longitude: 0,
    },
  ],
};

describe('changeNotice', () => {
  it('keeps the notice when nothing changed', () => {
    expect(changeNotice(null, idle, true, BEFORE)).toBeUndefined();
    expect(changeNotice(withOffer('a'), withOffer('a'), true, BEFORE)).toBeUndefined();
    expect(changeNotice(withPickup, withPickup, false, BEFORE)).toBeUndefined();
  });

  it('clears the notice for a new offer', () => {
    expect(changeNotice(idle, withOffer('a'), true, BEFORE)).toBeNull();
    expect(changeNotice(withOffer('a'), withOffer('b'), true, BEFORE)).toBeNull();
  });

  it('explains an offer that closed by itself, but only on shift', () => {
    expect(changeNotice(withOffer('a'), idle, true, BEFORE)).toBe(CLOSED_NOTICE);
    expect(changeNotice(withOffer('a'), idle, false, BEFORE)).toBeNull();
    expect(changeNotice(withOffer('a'), withPickup, true, BEFORE)).toBeNull();
  });

  it('explains a pickup that is gone', () => {
    expect(changeNotice(withPickup, idle, false, Date.parse(DEADLINE))).toBe(
      PICKUP_OVERDUE_NOTICE,
    );
    expect(changeNotice(withPickup, idle, true, BEFORE)).toBe(PICKUP_GONE_NOTICE);
    // Also when the server already sent a new offer.
    expect(changeNotice(withPickup, withOffer('b'), true, Date.parse(DEADLINE))).toBe(
      PICKUP_OVERDUE_NOTICE,
    );
  });
});

describe('answerNotice', () => {
  it('uses the server answer', () => {
    expect(answerNotice('decline', { answer: 'declined' }, false)).toBe(ANSWER_NOTICE.declined);
    expect(answerNotice('accept', { answer: 'already_taken' }, false)).toBe(
      ANSWER_NOTICE.already_taken,
    );
    expect(answerNotice('accept', { error: 'x' }, false)).toEqual({ text: 'x', tone: 'err' });
  });

  it('recognises an accepted pickup when the first reply was lost', () => {
    expect(answerNotice('accept', { answer: 'already_taken' }, true)).toBe(ANSWER_NOTICE.accepted);
    expect(answerNotice('accept', { error: 'x' }, true)).toBe(ANSWER_NOTICE.accepted);
  });
});
