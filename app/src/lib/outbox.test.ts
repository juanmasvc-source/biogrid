import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  Outbox,
  pendingBinChange,
  pendingScan,
  type BinChange,
  type OutboxEntry,
  type QrScan,
  type SendResult,
} from './outbox';

const KEY = 'biogrid.outbox.v1.u1';
let stored: Map<string, string>;
let full = false;

beforeEach(() => {
  stored = new Map();
  full = false;
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => stored.get(key) ?? null,
    setItem: (key: string, value: string) => {
      if (full) throw new DOMException('full', 'QuotaExceededError');
      stored.set(key, value);
    },
    removeItem: (key: string) => void stored.delete(key),
  });
});

const change = (id: string, extra: Partial<BinChange> = {}): BinChange => ({
  kind: 'bin',
  id,
  binId: 'b1',
  binLabel: 'Contenedor A',
  fillLevel: 'p75',
  clean: false,
  baseVersion: 'v0',
  baseRequestId: 'r0',
  savedAt: 1,
  attempted: false,
  ...extra,
});
const scan = (id: string, extra: Partial<QrScan> = {}): QrScan => ({
  kind: 'qr',
  id,
  requestId: 'r1',
  binLabel: 'Contenedor A',
  qrText: 'QR-1',
  savedAt: 1,
  attempted: false,
  ...extra,
});

const LOST: SendResult = { kind: 'retry', cause: 'lost' };
const nothing = () => {};
const open = () => false;
const entries = (outbox: Outbox) => outbox.getState().entries;

/** Sends with the given answers, in order, and returns what was sent. */
async function flush(outbox: Outbox, ...answers: SendResult[]) {
  const sent: OutboxEntry[] = [];
  const settled = vi.fn();
  await outbox.flush(
    async (entry) => {
      sent.push(entry);
      return answers.shift() ?? LOST;
    },
    settled,
    open,
  );
  return { sent, settled };
}

describe('what stays on the device', () => {
  it('survives closing the app, for its own user only', () => {
    new Outbox('u1').add(change('c1'));
    expect(entries(new Outbox('u1'))).toEqual([change('c1')]);
    expect(entries(new Outbox('u2'))).toEqual([]);
  });

  it('leaves nothing behind once everything was sent', async () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1'));
    await flush(outbox, { kind: 'done' });
    expect(stored.size).toBe(0);
  });

  it('ignores what it cannot understand', () => {
    stored.set(KEY, 'not json');
    expect(entries(new Outbox('u1'))).toEqual([]);
    stored.set(KEY, JSON.stringify([{ kind: 'bin', id: 'x' }, null, scan('s1')]));
    expect(entries(new Outbox('u1'))).toEqual([scan('s1')]);
  });

  it('keeps working, and says so, when the device cannot store it', async () => {
    const outbox = new Outbox('u1');
    full = true;
    outbox.add(change('c1'));
    expect(outbox.getState().durable).toBe(false);
    expect(entries(outbox)).toHaveLength(1);
    const { sent } = await flush(outbox, { kind: 'done', version: 'v1' });
    expect(sent).toHaveLength(1);
    expect(entries(outbox)).toEqual([]);
  });
});

describe('several changes of one bin', () => {
  it('keeps only the last when none was sent, with the first base', () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    outbox.add(change('c2', { fillLevel: 'p80_90', clean: true, baseVersion: 'other' }));
    expect(entries(outbox)).toEqual([
      change('c2', { fillLevel: 'p80_90', clean: true, baseVersion: 'v0' }),
    ]);
  });

  it('sends one that may have arrived again, with the same id, and then the next on top', async () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    await flush(outbox, LOST);
    outbox.add(change('c2', { fillLevel: 'p80_90' }));
    outbox.add(change('c3', { fillLevel: 'p80_90', clean: true }));
    expect(entries(outbox).map((e) => e.id)).toEqual(['c1', 'c3']);
    expect(pendingBinChange(entries(outbox), 'b1')?.clean).toBe(true);

    const { sent } = await flush(
      outbox,
      { kind: 'done', version: 'v1' },
      { kind: 'done', version: 'v2' },
    );
    expect(sent.map((e) => [e.id, (e as BinChange).baseVersion])).toEqual([
      ['c1', 'v0'],
      ['c3', 'v1'],
    ]);
    expect(entries(outbox)).toEqual([]);
  });

  it('drops what was decided on the same old state, with one explanation', async () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    await flush(outbox, LOST);
    outbox.add(change('c2', { fillLevel: 'p80_90' }));
    const { sent } = await flush(outbox, { kind: 'failed', reason: 'collected' });
    expect(sent).toHaveLength(1);
    expect(entries(outbox)).toMatchObject([
      { id: 'c2', fillLevel: 'p80_90', failure: 'collected' },
    ]);
    expect(pendingBinChange(entries(outbox), 'b1')).toBeUndefined();
  });

  it('forgets a failure when the user changes that bin again or reads it', async () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    outbox.add(change('other', { binId: 'b2' }));
    await flush(outbox, { kind: 'failed', reason: 'changed' }, { kind: 'failed', reason: 'changed' });
    outbox.add(change('c2', { baseVersion: 'v9' }));
    expect(entries(outbox)).toMatchObject([{ id: 'other' }, { id: 'c2', baseVersion: 'v9' }]);
    outbox.remove('other');
    expect(entries(outbox)).toHaveLength(1);
  });
});

describe('sending', () => {
  it('stops at a lost reply and keeps everything in order', async () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    outbox.add(change('c2', { binId: 'b2' }));
    const { sent, settled } = await flush(outbox, LOST);
    expect(sent).toHaveLength(1);
    expect(settled).not.toHaveBeenCalled();
    expect(entries(outbox).map((e) => e.attempted)).toEqual([true, false]);
  });

  it('does not let one stuck entry hold the others, but keeps the order of a bin', async () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    await flush(outbox, LOST);
    outbox.add(change('c2'));
    outbox.add(change('c3', { binId: 'b2' }));
    const { sent } = await flush(
      outbox,
      { kind: 'retry', cause: 'server' },
      { kind: 'done', version: 'v1' },
    );
    expect(sent.map((e) => e.id)).toEqual(['c1', 'c3']);
    expect(entries(outbox).map((e) => e.id)).toEqual(['c1', 'c2']);
  });

  it('asks for a new sign-in without losing anything', async () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1'));
    await flush(outbox, { kind: 'retry', cause: 'session' });
    expect(outbox.getState().needsSession).toBe(true);
    expect(pendingScan(entries(outbox), 'r1')).toBeDefined();
    await flush(outbox, { kind: 'done' });
    expect(outbox.getState().needsSession).toBe(false);
  });

  it('joins a flush in progress instead of sending twice', async () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1'));
    let reply!: (result: SendResult) => void;
    const send = vi.fn(() => new Promise<SendResult>((resolve) => (reply = resolve)));
    const first = outbox.flush(send, nothing, open);
    const second = outbox.flush(send, nothing, open);
    expect(outbox.getState()).toMatchObject({ sendingId: 's1', firstTry: true });
    reply({ kind: 'done' });
    await Promise.all([first, second]);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('marks an entry as sent before it leaves, in case the app dies there', () => {
    const outbox = new Outbox('u1');
    outbox.add(change('c1'));
    void outbox.flush(() => new Promise(() => {}), nothing, open);
    expect(entries(new Outbox('u1'))[0].attempted).toBe(true);
  });

  it('sends nothing after signing out, and does not trust a refusal that arrives then', async () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1'));
    outbox.add(scan('s2', { requestId: 'r2' }));
    let stopped = false;
    const send = vi.fn(async (): Promise<SendResult> => {
      stopped = true;
      return { kind: 'failed', reason: 'not_active' };
    });
    await outbox.flush(send, nothing, () => stopped);
    expect(send).toHaveBeenCalledTimes(1);
    expect(entries(outbox).every((e) => e.failure === undefined)).toBe(true);
  });

  it('treats a crash in the sender as a lost reply', async () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1'));
    await outbox.flush(() => Promise.reject(new Error('x')), nothing, open);
    expect(entries(outbox)).toHaveLength(1);
  });
});

describe('QR codes', () => {
  it('keeps one code per pickup: the last one scanned', () => {
    const outbox = new Outbox('u1');
    outbox.add(scan('s1', { qrText: 'wrong' }));
    outbox.add(scan('s2', { qrText: 'right' }));
    outbox.add(scan('s3', { requestId: 'r2' }));
    expect(entries(outbox).map((e) => e.id)).toEqual(['s2', 's3']);
  });
});

describe('two tabs of the same user', () => {
  it('see each other and do not bring back what the other one sent', async () => {
    const a = new Outbox('u1');
    const b = new Outbox('u1');
    a.add(change('c1'));
    b.reload();
    expect(entries(b)).toHaveLength(1);
    b.add(change('c2', { binId: 'b2' }));
    await flush(a, { kind: 'done', version: 'v1' }, { kind: 'done', version: 'v1' });
    b.add(scan('s1'));
    expect(entries(b).map((e) => e.id)).toEqual(['s1']);
  });

  it('ignores a late refusal of something the other tab settled', async () => {
    const a = new Outbox('u1');
    a.add(change('c1'));
    const b = new Outbox('u1');
    await b.flush(
      async () => {
        await flush(a, { kind: 'done', version: 'v1' });
        return { kind: 'failed', reason: 'changed' };
      },
      nothing,
      open,
    );
    expect(entries(b)).toEqual([]);
  });
});
