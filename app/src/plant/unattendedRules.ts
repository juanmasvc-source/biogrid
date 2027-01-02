import { formatClockTime } from '../lib/clockTime';

const DAY_MONTH = new Intl.DateTimeFormat('es-EC', { day: 'numeric', month: 'short' });

/** "14:05" for a request of today; with the day when it is older. */
export function formatRequestedAt(iso: string, now: Date): string {
  const date = new Date(iso);
  const time = formatClockTime(iso);
  return date.toDateString() === now.toDateString() ? time : `${DAY_MONTH.format(date)}, ${time}`;
}

/** Consecutive requests of the kitchen that ended without a recycler. */
export function attemptsLabel(attempts: number): string {
  return attempts === 1 ? '1 intento' : `${attempts} intentos`;
}
