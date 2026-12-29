/**
 * TEMPORARY (ADR-0007): counts what reaches JavaScript while the Android app is
 * hidden, to find where background sharing stops. Counts, times and error codes
 * only: never pass a position, a token or an error message in here.
 */

/** An event handled this long after Android produced it was held back. */
export const LATE_MS = 10_000;

export interface Counter {
  count: number;
  lastAt: number | null;
}

const COUNTERS = [
  'clock',
  'beat',
  'beatLate',
  'plugin',
  'pluginLate',
  'skippedBusy',
  'skippedRecent',
  'started',
  'succeeded',
  'failed',
] as const;
export type CounterName = (typeof COUNTERS)[number];

export interface JsDiagnostics extends Record<CounterName, Counter> {
  since: number;
  /** Error code to count. */
  codes: Record<string, number>;
  slowestMs: number;
}

export interface UploadFailure {
  status: number;
  code?: string;
  message?: string;
}

function empty(): JsDiagnostics {
  const counters = Object.fromEntries(
    COUNTERS.map((name) => [name, { count: 0, lastAt: null }]),
  ) as Record<CounterName, Counter>;
  return { ...counters, since: Date.now(), codes: {}, slowestMs: 0 };
}

let data = empty();
/** The last time the page was hidden; `to` is null while it still is. */
let hiddenSpan: { from: number; to: number | null } | null = null;

const isHidden = () => document.visibilityState !== 'visible';

function add(name: CounterName): void {
  data[name] = { count: data[name].count + 1, lastAt: Date.now() };
}

/** Events held back arrive when the app is already on screen again. */
function happenedHidden(at: number | undefined): boolean {
  if (isHidden()) return true;
  if (at === undefined || !hiddenSpan) return false;
  return at >= hiddenSpan.from && at <= (hiddenSpan.to ?? Date.now());
}

export function countEvent(source: 'beat' | 'plugin', at?: number, hidden = false): void {
  if (!hidden && !happenedHidden(at)) return;
  const late = at !== undefined && Date.now() - at > LATE_MS;
  add(late ? `${source}Late` : source);
}

export function countSkipped(reason: 'skippedBusy' | 'skippedRecent'): void {
  if (isHidden()) add(reason);
}

/** Call when an upload starts, and the result when it ends, wherever that is. */
export function countUpload(): (sent: boolean, failure?: UploadFailure) => void {
  if (!isHidden()) return () => {};
  add('started');
  const run = data;
  const startedAt = Date.now();
  return (sent, failure) => {
    // Started before the counters were reset.
    if (run !== data) return;
    data.slowestMs = Math.max(data.slowestMs, Date.now() - startedAt);
    add(sent ? 'succeeded' : 'failed');
    if (!sent) {
      const code = failureCode(failure);
      data.codes[code] = (data.codes[code] ?? 0) + 1;
    }
  };
}

/** A short code. The message is only compared, because it may quote the data. */
export function failureCode(failure?: UploadFailure): string {
  if (!failure) return 'DESCONOCIDO';
  if (failure.status === 0) {
    return failure.message?.includes('AbortError') ? 'TIEMPO_AGOTADO' : 'SIN_RED';
  }
  const code = failure.code && /^[A-Za-z0-9]{1,10}$/.test(failure.code) ? failure.code : null;
  return code ? `HTTP ${failure.status} ${code}` : `HTTP ${failure.status}`;
}

export function readDiagnostics(): JsDiagnostics {
  return { ...data, codes: { ...data.codes } };
}

export function resetDiagnostics(): void {
  data = empty();
  hiddenSpan = null;
}

/** Follows the page being hidden, and whether its own timers run meanwhile. */
export function watchHidden(): () => void {
  function onChange() {
    if (isHidden()) hiddenSpan = { from: Date.now(), to: null };
    else if (hiddenSpan) hiddenSpan = { ...hiddenSpan, to: Date.now() };
  }
  document.addEventListener('visibilitychange', onChange);
  const timer = window.setInterval(() => {
    if (isHidden()) add('clock');
  }, 5_000);
  return () => {
    document.removeEventListener('visibilitychange', onChange);
    window.clearInterval(timer);
  };
}
