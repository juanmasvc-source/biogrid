/**
 * Entry to the notifications of offers in the Android app (ADR-0008). It loads
 * the native code on demand; on the web everything here does nothing. Showing a
 * notification needs none of this: Android does it with the web view stopped.
 */
import { isNativeApp } from '../lib/platform';

export type PushStatus =
  /** Offers ring also with the app minimized, locked, or closed. */
  | 'ready'
  /** Registered, but the person blocked or silenced the notifications. */
  | 'blocked'
  /** Not registered (yet): offers ring only with the app on screen. */
  | 'failed';

/** Set while this phone may be registered, so that signing out undoes it. */
const KEY = 'biogrid.push';
let ready = false;

/** True while an offer that arrives with the app hidden rings by itself. */
export const isOfferPushReady = () => ready;

/** Registers this phone and keeps trying until the returned function is called. */
export function watchOfferPush(report: (status: PushStatus) => void): () => void {
  if (!isNativeApp) return () => {};
  let stopped = false;
  let stop = () => {};
  try {
    localStorage.setItem(KEY, '1');
  } catch {
    // Without storage the phone is only forgotten by the server.
  }
  void import('./offerPush').then((native) => {
    if (stopped) return;
    stop = native.startOfferPush((status) => {
      ready = status === 'ready';
      report(status);
    });
  });
  return () => {
    stopped = true;
    ready = false;
    stop();
  };
}

/** When there is no session: this phone must not receive anything else. */
export function forgetPhone(): void {
  if (!isNativeApp) return;
  ready = false;
  try {
    if (localStorage.getItem(KEY) === null) return;
    // Before asking: somebody may sign in and register again meanwhile.
    localStorage.removeItem(KEY);
  } catch {
    return;
  }
  void import('./offerPush').then(async (native) => {
    // Otherwise it is tried again the next time the app opens without a session.
    if (!(await native.unregisterPhone())) localStorage.setItem(KEY, '1');
  });
}

/** Removes the notification of an offer that is over. */
export function closeOfferNotification(offerId: string): void {
  if (!isNativeApp) return;
  void import('./offerPush').then((native) => native.closeNotification(offerId));
}
