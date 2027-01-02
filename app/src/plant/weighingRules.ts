import { OFFLINE, UNCONFIRMED } from '../lib/requestErrors';

export interface Notice {
  text: string;
  tone: 'ok' | 'warn' | 'err' | 'neutral';
}

type Parsed = { kind: 'blank' } | { kind: 'invalid' } | { kind: 'too_precise' } | { kind: 'ok'; value: number };

/** Reads a weight typed with a comma or a dot as decimal separator. */
export function parseKg(text: string): Parsed {
  const trimmed = text.trim();
  if (trimmed === '') return { kind: 'blank' };
  const match = /^(-?)(\d+)(?:[.,](\d+))?$/.exec(trimmed);
  if (!match) return { kind: 'invalid' };
  const decimals = match[3] ?? '';
  if (decimals.length > 2) return { kind: 'too_precise' };
  // Work in hundredths so 12,3 - 0,1 gives exactly 12,2.
  const hundredths = Number(match[2]) * 100 + Number(decimals.padEnd(2, '0'));
  return { kind: 'ok', value: (match[1] ? -hundredths : hundredths) / 100 };
}

export type Weighing =
  | { ok: true; grossKg: number; tareKg: number | null; netKg: number }
  | { ok: false; error: string };

/**
 * Checks the form before the confirmation step: gross > 0 and
 * 0 <= tare <= gross. A blank tare is sent as "no tare" (null), so the net
 * weight equals the gross weight. The server checks the same rules again.
 */
export function checkWeighing(grossText: string, tareText: string): Weighing {
  const gross = parseKg(grossText);
  if (gross.kind === 'blank') return { ok: false, error: 'Escribe el peso bruto.' };
  if (gross.kind === 'invalid') {
    return { ok: false, error: 'Escribe el peso bruto como número, por ejemplo 12,5.' };
  }
  if (gross.kind === 'too_precise') {
    return { ok: false, error: 'Usa como máximo 2 decimales en el peso bruto.' };
  }
  if (gross.value <= 0) return { ok: false, error: 'El peso bruto debe ser mayor que 0.' };

  const tare = parseKg(tareText);
  if (tare.kind === 'blank') {
    return { ok: true, grossKg: gross.value, tareKg: null, netKg: gross.value };
  }
  if (tare.kind === 'invalid') {
    return { ok: false, error: 'Escribe la tara como número, por ejemplo 1,2.' };
  }
  if (tare.kind === 'too_precise') {
    return { ok: false, error: 'Usa como máximo 2 decimales en la tara.' };
  }
  if (tare.value < 0) return { ok: false, error: 'La tara no puede ser negativa.' };
  if (tare.value > gross.value) {
    return { ok: false, error: 'La tara no puede ser mayor que el peso bruto.' };
  }
  const netKg = Math.round(gross.value * 100 - tare.value * 100) / 100;
  return { ok: true, grossKg: gross.value, tareKg: tare.value, netKg };
}

const KG = new Intl.NumberFormat('es-EC', { minimumFractionDigits: 0, maximumFractionDigits: 2 });

/** "12,5 kg" (Spanish decimal comma). */
export function formatKg(kg: number): string {
  return `${KG.format(kg)} kg`;
}

/** Net weight of a stored batch; the gross weight when no tare was recorded. */
export function netOf(weightKg: number, tareKg: number | null): number {
  return Math.round(weightKg * 100 - (tareKg ?? 0) * 100) / 100;
}

export function confirmLabel(netKg: number): string {
  return `Confirmar peso: ${formatKg(netKg)} neto`;
}

/** Start of the device's current day, for the "Pesados hoy" list. */
export function startOfLocalDay(now: Date): string {
  const start = new Date(now);
  start.setHours(0, 0, 0, 0);
  return start.toISOString();
}

/** Why `receive_batch` failed. The server alone decides whether a batch can be weighed. */
export type WeighFailure =
  | 'already_weighed'
  | 'invalid'
  | 'not_found'
  /** Not sent: the device has no network. */
  | 'offline'
  /** No reply: it may have been recorded. */
  | 'unconfirmed'
  | 'session'
  | 'forbidden'
  | 'failed';

/** Maps a Supabase error (SQLSTATE `code`, HTTP `status`) to a failure kind. */
export function weighFailure(code: string | undefined, status: number): WeighFailure {
  if (status === 0) return 'unconfirmed';
  if (status === 401) return 'session';
  if (code === '55000') return 'already_weighed';
  if (code === '22023' || code === '22003') return 'invalid';
  if (code === 'P0002') return 'not_found';
  if (code === '42501') return 'forbidden';
  return 'failed';
}

export const WEIGHED_NOTICE: Notice = { text: 'Pesaje registrado.', tone: 'ok' };

export const WEIGH_NOTICE: Record<WeighFailure, Notice> = {
  already_weighed: {
    text: 'Este lote ya fue pesado. El pesaje no se puede repetir.',
    tone: 'warn',
  },
  invalid: {
    text: 'El servidor rechazó los valores. Revisa el peso bruto y la tara.',
    tone: 'err',
  },
  not_found: { text: 'No encontramos este lote. Actualiza la lista.', tone: 'err' },
  offline: { text: OFFLINE, tone: 'err' },
  unconfirmed: { text: UNCONFIRMED, tone: 'err' },
  session: { text: 'Tu sesión venció. Cierra sesión y vuelve a ingresar.', tone: 'err' },
  forbidden: { text: 'Tu cuenta no puede registrar pesajes.', tone: 'err' },
  failed: { text: 'No pudimos registrar el pesaje. Vuelve a intentar.', tone: 'err' },
};
