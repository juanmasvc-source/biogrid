/**
 * Location while on shift in the Android app, also minimized or with the screen
 * off (ADR-0007). Android stops the web view soon after the app is hidden, so
 * this code only starts and stops a native service, which finds and sends the
 * position by itself and says how it went.
 */
import type { PluginListenerHandle } from '@capacitor/core';
import { supabase, supabaseProject } from '../lib/supabase';
import { getPosition, type Position } from './position';
import { ShiftLocation, type NativeStatus } from './shiftLocation';
import type { LocationStatus } from './shiftRules';

/** Without the notification, only with the app on screen, as on the web. */
const ON_SCREEN_MS = 60_000;

export interface SharingHandlers {
  /** Uploads a position with the app on screen; false when the server refused it. */
  send: (position: Position) => Promise<boolean>;
  report: (status: LocationStatus) => void;
  /** Asks the server whether the shift is still on. */
  check: () => void;
}

interface Session {
  stopped: boolean;
  listener: PluginListenerHandle | null;
  timer: number | null;
  onVisible: (() => void) | null;
}

let current: Session | null = null;
/** Starting and stopping the native side happen one after the other. */
let queue: Promise<unknown> = Promise.resolve();

function enqueue(task: () => Promise<void>): void {
  queue = queue.then(task).catch(() => {});
}

/** Run when the app loads: a reloaded web view may have left the service on. */
export function clearLeftoverSharing(): void {
  enqueue(() => ShiftLocation.stop());
}

/**
 * Stops sharing now; safe to call at any time. The service is told at once, not
 * after whatever is still starting, and again once that has finished.
 */
export function stopBackgroundSharing(): void {
  const session = current;
  if (!session) return;
  current = null;
  session.stopped = true;
  if (session.timer !== null) window.clearInterval(session.timer);
  if (session.onVisible) document.removeEventListener('visibilitychange', session.onVisible);
  void ShiftLocation.stop().catch(() => {});
  enqueue(async () => {
    await session.listener?.remove();
    // Nothing of a later session has started yet: it waits in the same queue.
    await ShiftLocation.stop();
  });
}

export function startBackgroundSharing({ send, report, check }: SharingHandlers): void {
  stopBackgroundSharing();
  const session: Session = { stopped: false, listener: null, timer: null, onVisible: null };
  current = session;

  function onStatus(status: NativeStatus) {
    if (session.stopped) return;
    if (status !== 'ended') {
      report(status);
      return;
    }
    // The answer normally turns the shift off here. If it does not, the screen
    // must not claim that the location is shared.
    report('send_failed');
    check();
  }

  /** Without the notification nothing is shared from the background. */
  function shareOnScreenOnly() {
    let sending = false;
    async function tick() {
      if (session.stopped || sending || document.visibilityState !== 'visible') return;
      sending = true;
      try {
        const position = await getPosition();
        if (session.stopped) return;
        if (typeof position === 'string') {
          report(position);
          return;
        }
        const sent = await send(position);
        if (session.stopped) return;
        report(sent ? 'foreground_only' : 'send_failed');
        if (!sent) check();
      } finally {
        sending = false;
      }
    }
    session.onVisible = () => void tick();
    document.addEventListener('visibilitychange', session.onVisible);
    session.timer = window.setInterval(() => void tick(), ON_SCREEN_MS);
    void tick();
  }

  async function begin() {
    const allowed = await ShiftLocation.prepare();
    if (session.stopped) return;
    if (!allowed.location) {
      report('denied');
      return;
    }
    if (!allowed.notifications) {
      shareOnScreenOnly();
      return;
    }

    // Renewed here if it is about to expire.
    const { data } = (await supabase?.auth.getSession()) ?? { data: null };
    if (session.stopped) return;
    if (!data?.session) {
      report('send_failed');
      return;
    }
    session.listener = await ShiftLocation.addListener('status', ({ status }) => onStatus(status));
    if (session.stopped) return;
    await ShiftLocation.start({ ...supabaseProject, accessToken: data.session.access_token });
  }

  enqueue(async () => {
    if (session.stopped) return;
    try {
      await begin();
    } catch {
      if (!session.stopped) report('unavailable');
    }
  });
}
