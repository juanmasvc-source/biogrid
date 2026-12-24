import { describe, expect, it } from 'vitest';
import { deadlineNotice } from './pickupDeadline';

// Local time on purpose: the recycler reads their own clock.
const deadline = new Date(2026, 11, 23, 9, 30);
const iso = deadline.toISOString();
const minutesBefore = (minutes: number) => deadline.getTime() - minutes * 60_000;

describe('deadlineNotice', () => {
  it('shows the time limit in 24-hour format', () => {
    expect(deadlineNotice(iso, minutesBefore(120))).toEqual({
      text: 'Recoge antes de las 09:30.',
      tone: 'neutral',
    });
    const midnight = new Date(2026, 11, 24, 0, 10).toISOString();
    expect(deadlineNotice(midnight, minutesBefore(0)).text).toContain('00:10');
  });

  it('warns from 30 minutes before', () => {
    expect(deadlineNotice(iso, minutesBefore(30) - 1).tone).toBe('neutral');
    expect(deadlineNotice(iso, minutesBefore(30))).toEqual({
      text: 'Te quedan 30 minutos. Recoge antes de las 09:30.',
      tone: 'warn',
    });
    expect(deadlineNotice(iso, minutesBefore(0.5)).text).toContain('Te queda 1 minuto.');
  });

  it('says when the time is over', () => {
    expect(deadlineNotice(iso, minutesBefore(0)).tone).toBe('err');
  });
});
