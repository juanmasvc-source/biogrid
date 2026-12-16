import { supabase } from './supabase';

const RESYNC_MS = 10 * 60_000;

let offsetMs = 0;
let syncedAt: number | null = null;

/**
 * Milliseconds to add to the device clock to get the server clock. Assumes the
 * server answered halfway between sending the request and receiving the reply.
 */
export function clockOffsetMs(serverTime: string, sentAt: number, receivedAt: number): number {
  return Date.parse(serverTime) - (sentAt + receivedAt) / 2;
}

/** Best estimate of the server clock; the device clock until the first sync. */
export function serverNow(): number {
  return Date.now() + offsetMs;
}

/** Syncs when needed. On failure the previous offset is kept. */
export async function syncServerClock(): Promise<void> {
  if (!supabase) return;
  const sentAt = Date.now();
  if (syncedAt !== null && Math.abs(sentAt - syncedAt) < RESYNC_MS) return;
  const { data, error } = await supabase.rpc('server_time');
  if (error) return;
  const receivedAt = Date.now();
  offsetMs = clockOffsetMs(data, sentAt, receivedAt);
  syncedAt = receivedAt;
}
