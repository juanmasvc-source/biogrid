import type { FillLevel } from './database.types';

/**
 * What a user did without signal, kept on the device until the server answers
 * (ADR-0012). One list per user in localStorage. It holds no coordinates, and
 * the server decides whether a late send still counts.
 */

/** Why the server did not apply a send. It is never tried again. */
export type SendFailure =
  // Bin changes: something newer is on the server.
  | 'request_active'
  | 'collected'
  | 'rejected'
  | 'changed'
  // QR codes.
  | 'wrong_code'
  | 'overdue'
  | 'not_active'
  /** Any other refusal. */
  | 'refused';

interface EntryBase {
  /** Random. The server uses it to recognize a repeated bin change. */
  id: string;
  binLabel: string;
  /** Device time, only to show it. */
  savedAt: number;
  /** It was sent at least once, so the server may already have it. */
  attempted: boolean;
  failure?: SendFailure;
}

export interface BinChange extends EntryBase {
  kind: 'bin';
  binId: string;
  fillLevel: FillLevel;
  clean: boolean;
  /**
   * `updated_at` of the bin on the screen, exactly as the server wrote it. Null
   * while an earlier change of the same bin waits: its result gives the version.
   */
  baseVersion: string | null;
  /** Last pickup request on the screen. */
  baseRequestId: string | null;
}

export interface QrScan extends EntryBase {
  kind: 'qr';
  requestId: string;
  qrText: string;
}

export type OutboxEntry = BinChange | QrScan;

export type SendResult =
  /** `version`: the bin's `updated_at` written by that change. */
  | { kind: 'done'; version?: string }
  | { kind: 'failed'; reason: SendFailure }
  /** Still pending. `lost`: no reply, so the rest would fail too. */
  | { kind: 'retry'; cause: 'lost' | 'session' | 'server' };

export const isPending = (entry: OutboxEntry) => entry.failure === undefined;

const sameTarget = (a: OutboxEntry, b: OutboxEntry) =>
  a.kind === 'bin'
    ? b.kind === 'bin' && a.binId === b.binId
    : b.kind === 'qr' && a.requestId === b.requestId;

/** The project targets ES2020, which has no findLast(). */
function lastOf<T>(items: readonly T[]): T | undefined {
  return items[items.length - 1];
}

/** The state that the user sees for a bin: the last pending change. */
export function pendingBinChange(
  entries: readonly OutboxEntry[],
  binId: string,
): BinChange | undefined {
  return lastOf(
    entries.filter(
      (entry): entry is BinChange =>
        entry.kind === 'bin' && entry.binId === binId && isPending(entry),
    ),
  );
}

export function pendingScan(
  entries: readonly OutboxEntry[],
  requestId: string,
): QrScan | undefined {
  return entries.find(
    (entry): entry is QrScan =>
      entry.kind === 'qr' && entry.requestId === requestId && isPending(entry),
  );
}

/**
 * Adds an entry and drops the failures it answers. A change that was never sent
 * is replaced; one that may have arrived is kept, and the new one waits for its
 * result.
 */
export function addEntry(entries: readonly OutboxEntry[], entry: OutboxEntry): OutboxEntry[] {
  const kept = entries.filter((other) => isPending(other) || !sameTarget(other, entry));
  const last = lastOf(kept.filter((other) => sameTarget(other, entry)));
  if (!last) return [...kept, entry];
  if (entry.kind === 'qr') {
    // The server records a pickup once, whatever was sent before.
    return kept.map((other) => (other === last ? entry : other));
  }
  const before = last as BinChange;
  const next = { ...entry, baseRequestId: before.baseRequestId };
  return before.attempted
    ? [...kept, { ...next, baseVersion: null }]
    : kept.map((other) => (other === last ? { ...next, baseVersion: before.baseVersion } : other));
}

/** Applies the server's answer. An entry that is gone (another tab) is ignored. */
export function settleEntry(
  entries: readonly OutboxEntry[],
  id: string,
  result: Exclude<SendResult, { kind: 'retry' }>,
): OutboxEntry[] {
  const entry = entries.find((other) => other.id === id);
  if (!entry || !isPending(entry)) return [...entries];
  const rest = entries.filter((other) => other !== entry);
  const followers = rest.filter((other) => isPending(other) && sameTarget(other, entry));

  if (result.kind === 'done') {
    return rest.map((other) =>
      other === followers[0] && other.kind === 'bin'
        ? { ...other, baseVersion: result.version ?? null }
        : other,
    );
  }
  // What came after was decided on the same old state: one failure tells it all.
  const shown = lastOf(followers) ?? entry;
  return [
    ...rest.filter((other) => !followers.includes(other)),
    { ...shown, failure: result.reason },
  ];
}

const FILL_LEVELS = ['empty', 'p50', 'p75', 'p80_90'];
const isText = (value: unknown): value is string => typeof value === 'string';
const isTextOrNull = (value: unknown) => value === null || isText(value);

function isEntry(value: unknown): value is OutboxEntry {
  if (typeof value !== 'object' || value === null) return false;
  const entry = value as Record<string, unknown>;
  if (
    !isText(entry.id) ||
    !isText(entry.binLabel) ||
    typeof entry.savedAt !== 'number' ||
    typeof entry.attempted !== 'boolean' ||
    (entry.failure !== undefined && !isText(entry.failure))
  ) {
    return false;
  }
  if (entry.kind === 'qr') return isText(entry.requestId) && isText(entry.qrText);
  return (
    entry.kind === 'bin' &&
    isText(entry.binId) &&
    FILL_LEVELS.includes(entry.fillLevel as string) &&
    typeof entry.clean === 'boolean' &&
    isTextOrNull(entry.baseVersion) &&
    isTextOrNull(entry.baseRequestId)
  );
}

function parse(raw: string | null): OutboxEntry[] {
  if (!raw) return [];
  try {
    const value: unknown = JSON.parse(raw);
    return Array.isArray(value) ? value.filter(isEntry) : [];
  } catch {
    return [];
  }
}

const KEY_PREFIX = 'biogrid.outbox.v1.';

export interface OutboxState {
  entries: readonly OutboxEntry[];
  /** Entry on its way right now. */
  sendingId: string | null;
  /** It is that entry's first try, so there is no reason to call it delayed. */
  firstTry: boolean;
  /** The server asked for a new sign-in. */
  needsSession: boolean;
  /** False when the device could not store the list: closing the app loses it. */
  durable: boolean;
}

/** The list of one user. Storage is read again before every change: another tab may share it. */
export class Outbox {
  private readonly key: string;
  private readonly listeners = new Set<() => void>();
  private raw: string | null = null;
  private state: OutboxState = {
    entries: [],
    sendingId: null,
    firstTry: false,
    needsSession: false,
    durable: true,
  };
  private running: Promise<void> | null = null;

  constructor(userId: string) {
    this.key = KEY_PREFIX + userId;
    this.reload();
  }

  getState = (): OutboxState => this.state;

  subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => void this.listeners.delete(listener);
  };

  /** Reads what is stored, for changes made by another tab. */
  reload = (): void => {
    // What could not be stored lives only here.
    if (!this.state.durable) return;
    let raw: string | null;
    try {
      raw = localStorage.getItem(this.key);
    } catch {
      return;
    }
    if (raw === this.raw) return;
    this.raw = raw;
    this.update({ entries: parse(raw) });
  };

  add(entry: OutboxEntry): void {
    this.change((entries) => addEntry(entries, entry));
  }

  /** Removes a failure that the user has read, or a pending entry they gave up. */
  remove(id: string): void {
    this.change((entries) => entries.filter((entry) => entry.id !== id));
  }

  /**
   * Sends everything pending, oldest first and one at a time. A second call
   * joins the one in progress. `onSettled` runs just before the list changes, so
   * the screen never shows the old state in between. `isStopped` is asked before each send, so nothing
   * goes out with the session of another user.
   */
  flush(
    send: (entry: OutboxEntry) => Promise<SendResult>,
    onSettled: (entry: OutboxEntry, result: SendResult) => void,
    isStopped: () => boolean,
  ): Promise<void> {
    this.running ??= this.sendAll(send, onSettled, isStopped).finally(() => {
      this.running = null;
    });
    return this.running;
  }

  private async sendAll(
    send: (entry: OutboxEntry) => Promise<SendResult>,
    onSettled: (entry: OutboxEntry, result: SendResult) => void,
    isStopped: () => boolean,
  ): Promise<void> {
    const waiting: OutboxEntry[] = [];
    while (!isStopped()) {
      this.reload();
      const entry = this.state.entries.find(
        (other) => isPending(other) && !waiting.some((held) => sameTarget(held, other)),
      );
      if (!entry) return;

      // Stored before it leaves: from here on, the server may have it.
      if (!entry.attempted) {
        this.change((entries) =>
          entries.map((other) => (other.id === entry.id ? { ...other, attempted: true } : other)),
        );
      }
      this.update({ sendingId: entry.id, firstTry: !entry.attempted });
      let result: SendResult;
      try {
        result = await send(entry);
      } catch {
        result = { kind: 'retry', cause: 'lost' };
      }
      this.update({
        sendingId: null,
        needsSession: result.kind === 'retry' && result.cause === 'session',
      });

      if (result.kind === 'retry') {
        if (result.cause !== 'server') return;
        // Only this one is stuck; the others can still go.
        waiting.push(entry);
        continue;
      }
      // After signing out, a refusal may be about the session: ask again later.
      if (result.kind === 'failed' && isStopped()) return;
      const settled = result;
      onSettled(entry, settled);
      this.change((entries) => settleEntry(entries, entry.id, settled));
    }
  }

  private change(next: (entries: readonly OutboxEntry[]) => OutboxEntry[]): void {
    this.reload();
    const entries = next(this.state.entries);
    try {
      if (entries.length === 0) localStorage.removeItem(this.key);
      else localStorage.setItem(this.key, JSON.stringify(entries));
      this.raw = entries.length === 0 ? null : JSON.stringify(entries);
      this.update({ entries, durable: true });
    } catch {
      this.update({ entries, durable: false });
    }
  }

  private update(change: Partial<OutboxState>): void {
    this.state = { ...this.state, ...change };
    this.listeners.forEach((listener) => listener());
  }
}

const outboxes = new Map<string, Outbox>();

/** The same list for every screen of a user. */
export function getOutbox(userId: string): Outbox {
  let outbox = outboxes.get(userId);
  if (!outbox) {
    outbox = new Outbox(userId);
    outboxes.set(userId, outbox);
  }
  return outbox;
}
