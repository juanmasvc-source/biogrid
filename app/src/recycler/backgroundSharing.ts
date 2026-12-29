/**
 * Location while on shift in the Android app, also minimized or with the screen
 * off (ADR-0007). Positions are only passed to `send`: never log or show one.
 *
 * Two pieces work together. The background geolocation plugin runs the
 * foreground service and its notification. `ShiftHeartbeat` (our own, native)
 * asks for the position every `BEAT_MS`, so that a phone lying still reports.
 */
import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';
import type { BackgroundGeolocationPlugin } from '@capacitor-community/background-geolocation';
import { countEvent, countSkipped, countUpload, type UploadFailure } from './backgroundDiagnostics';
import { getPosition, type Position } from './position';
import { Heartbeat, type Beat } from './shiftHeartbeat';
import type { LocationStatus } from './shiftRules';

const Geolocation = registerPlugin<BackgroundGeolocationPlugin>('BackgroundGeolocation');

export const BEAT_MS = 30_000;
/** With both sources reporting, one upload per this long is enough. */
export const MIN_GAP_MS = 25_000;
/** Without the notification, only with the app on screen, as on the web. */
const ON_SCREEN_MS = 60_000;
/** Lets a reload of the web view remove the watcher it left behind. */
const WATCHER_KEY = 'biogrid.locationWatcher';

export interface SharingHandlers {
  /** Uploads a position; false when the server did not take it. */
  send: (position: Position, onFailure: (failure: UploadFailure) => void) => Promise<boolean>;
  report: (status: LocationStatus) => void;
  /** Asks the server whether the shift is still on. */
  check: () => void;
}

interface Session {
  stopped: boolean;
  watcherId: string | null;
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

function rememberWatcher(id: string | null): void {
  try {
    if (id) localStorage.setItem(WATCHER_KEY, id);
    else localStorage.removeItem(WATCHER_KEY);
  } catch {
    // Only the cleanup after a reload is lost.
  }
}

function leftoverWatcher(): string | null {
  try {
    return localStorage.getItem(WATCHER_KEY);
  } catch {
    return null;
  }
}

/** Run when the app loads: a reloaded web view may have left sharing on. */
export function clearLeftoverSharing(): void {
  enqueue(async () => {
    const id = leftoverWatcher();
    const { wasRunning } = await Heartbeat.stop();
    // Only in the same process is the service known to be there. Calling the
    // plugin before that would crash the app, and after a new process nothing
    // of the old one is left anyway.
    if (id && wasRunning) await Geolocation.removeWatcher({ id });
    rememberWatcher(null);
  });
}

async function teardown(session: Session): Promise<void> {
  if (session.timer !== null) window.clearInterval(session.timer);
  if (session.onVisible) document.removeEventListener('visibilitychange', session.onVisible);
  await Heartbeat.stop().catch(() => {});
  await session.listener?.remove();
  if (session.watcherId) await Geolocation.removeWatcher({ id: session.watcherId });
  rememberWatcher(null);
}

/** Stops sharing now; the notification follows. Safe to call at any time. */
export function stopBackgroundSharing(): void {
  const session = current;
  if (!session) return;
  current = null;
  session.stopped = true;
  enqueue(() => teardown(session));
}

export function startBackgroundSharing({ send, report, check }: SharingHandlers): void {
  stopBackgroundSharing();
  const session: Session = {
    stopped: false,
    watcherId: null,
    listener: null,
    timer: null,
    onVisible: null,
  };
  current = session;

  let sending = false;
  let lastSentAt = -Infinity;
  /** What a successful upload means: in the background too, or only on screen. */
  let sharedAs: LocationStatus = 'shared';

  async function upload(position: Position) {
    if (session.stopped) return;
    if (sending) return countSkipped('skippedBusy');
    if (Date.now() - lastSentAt < MIN_GAP_MS) return countSkipped('skippedRecent');
    sending = true;
    lastSentAt = Date.now();
    let sent = false;
    let failure: UploadFailure | undefined;
    const finished = countUpload();
    try {
      sent = await send(position, (reason) => {
        failure = reason;
      });
    } finally {
      sending = false;
      finished(sent, failure);
    }
    if (session.stopped) return;
    report(sent ? sharedAs : 'send_failed');
    // The server may have refused it because the shift is no longer on.
    if (!sent) check();
  }

  function onBeat({ latitude, longitude, problem, at, hidden }: Beat) {
    if (session.stopped) return;
    countEvent('beat', at, hidden);
    if (latitude !== undefined && longitude !== undefined) void upload({ latitude, longitude });
    else if (problem) report(problem);
    // The web view's own timers may be slow in the background, and with no
    // position nothing else would notice that the server ended the shift.
    if (document.visibilityState !== 'visible') check();
  }

  /** Without the notification nothing is shared from the background. */
  function shareOnScreenOnly() {
    sharedAs = 'foreground_only';
    async function tick() {
      if (session.stopped || document.visibilityState !== 'visible') return;
      const position = await getPosition();
      if (session.stopped) return;
      if (typeof position === 'string') report(position);
      else await upload(position);
    }
    session.onVisible = () => void tick();
    document.addEventListener('visibilitychange', session.onVisible);
    session.timer = window.setInterval(() => void tick(), ON_SCREEN_MS);
    void tick();
  }

  async function begin() {
    const allowed = await Heartbeat.prepare();
    if (session.stopped) return;
    if (!allowed.location) {
      report('denied');
      return;
    }
    if (!allowed.notifications) {
      shareOnScreenOnly();
      return;
    }

    const id = await Geolocation.addWatcher(
      {
        backgroundTitle: 'BioGrid: turno activo',
        backgroundMessage: 'Compartiendo tu ubicación. Apaga el turno para detenerla.',
        requestPermissions: false,
        stale: false,
        distanceFilter: 0,
      },
      // Errors are ignored here: the heartbeat says why there is no position.
      (location) => {
        if (location) {
          countEvent('plugin', location.time ?? undefined);
          void upload({ latitude: location.latitude, longitude: location.longitude });
        }
      },
    );
    session.watcherId = id;
    rememberWatcher(id);
    if (session.stopped) return;

    session.listener = await Heartbeat.addListener('beat', onBeat);
    await Heartbeat.start({ intervalMs: BEAT_MS });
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
