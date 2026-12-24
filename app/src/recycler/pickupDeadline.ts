import type { Notice } from './offerRules';
import { formatClockTime } from '../lib/clockTime';

/** The recycler is warned when this much time is left. */
export const WARNING_MS = 30 * 60_000;

/** What to show about the time left to collect. Display only: the server decides. */
export function deadlineNotice(deadline: string, serverNowMs: number): Notice {
  const left = Date.parse(deadline) - serverNowMs;
  const time = formatClockTime(deadline);
  if (left <= 0) {
    return { text: `El plazo terminó a las ${time}.`, tone: 'err' };
  }
  if (left <= WARNING_MS) {
    const minutes = Math.ceil(left / 60_000);
    const unit = minutes === 1 ? 'Te queda 1 minuto' : `Te quedan ${minutes} minutos`;
    return { text: `${unit}. Recoge antes de las ${time}.`, tone: 'warn' };
  }
  return { text: `Recoge antes de las ${time}.`, tone: 'neutral' };
}
