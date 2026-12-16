import { describe, expect, it } from 'vitest';
import { clockOffsetMs } from '../lib/serverClock';
import { ANSWER_NOTICE, formatDistance, secondsLeft } from './offerRules';

const EXPIRES = '2026-12-15T12:00:30.000Z';
const at = (iso: string) => Date.parse(iso);

describe('secondsLeft', () => {
  it('counts whole seconds, rounding up', () => {
    expect(secondsLeft(EXPIRES, at('2026-12-15T12:00:00.000Z'))).toBe(30);
    expect(secondsLeft(EXPIRES, at('2026-12-15T12:00:00.100Z'))).toBe(30);
    expect(secondsLeft(EXPIRES, at('2026-12-15T12:00:29.999Z'))).toBe(1);
  });

  it('stops at zero', () => {
    expect(secondsLeft(EXPIRES, at(EXPIRES))).toBe(0);
    expect(secondsLeft(EXPIRES, at('2026-12-15T13:00:00.000Z'))).toBe(0);
  });

  it('reads the offset format that Postgres returns', () => {
    expect(
      secondsLeft('2026-12-15T12:00:30.5+00:00', at('2026-12-15T12:00:00.500Z')),
    ).toBe(30);
  });
});

describe('clockOffsetMs', () => {
  it('is zero when both clocks agree, whatever the latency', () => {
    const sent = at('2026-12-15T12:00:00.000Z');
    expect(clockOffsetMs('2026-12-15T12:00:00.200Z', sent, sent + 400)).toBe(0);
  });

  it.each([
    ['slow', -120_000],
    ['fast', 120_000],
  ])('corrects the countdown of a %s device clock', (_name, deviceError) => {
    const server = at('2026-12-15T12:00:10.000Z');
    const device = server + deviceError;
    const offset = clockOffsetMs(new Date(server).toISOString(), device - 50, device + 50);
    expect(offset).toBe(-deviceError);
    expect(secondsLeft(EXPIRES, device + offset)).toBe(20);
  });
});

describe('ANSWER_NOTICE', () => {
  it.each([
    ['accepted', 'ok', 'La recolección es tuya'],
    ['declined', 'neutral', 'Rechazaste'],
    ['expired', 'warn', 'Se acabó el tiempo'],
    ['already_taken', 'warn', 'ya no está disponible'],
  ] as const)('explains %s', (answer, tone, text) => {
    expect(ANSWER_NOTICE[answer].tone).toBe(tone);
    expect(ANSWER_NOTICE[answer].text).toContain(text);
  });
});

describe('formatDistance', () => {
  it.each([
    [null, 'Distancia no disponible'],
    [0, 'A menos de 100 m'],
    [200, 'A unos 200 m'],
    [1500, 'A unos 1,5 km'],
  ])('formats %s', (meters, text) => {
    expect(formatDistance(meters)).toBe(text);
  });
});
