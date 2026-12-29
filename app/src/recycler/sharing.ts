/**
 * Entry to the Android app's background location (ADR-0007). It loads the native
 * code on demand, so the web build never carries it.
 */
import { isNativeApp } from '../lib/platform';
import type { SharingHandlers } from './backgroundSharing';

/** Shares until the returned function is called. Only in the Android app. */
export function shareInBackground(handlers: SharingHandlers): () => void {
  let stopped = false;
  let stop = () => {};
  void import('./backgroundSharing').then((native) => {
    if (stopped) return;
    native.startBackgroundSharing(handlers);
    stop = native.stopBackgroundSharing;
  });
  return () => {
    stopped = true;
    stop();
  };
}

/** For signing out, from any screen. Does nothing on the web. */
export function stopSharing(): void {
  if (!isNativeApp) return;
  void import('./backgroundSharing').then((native) => native.stopBackgroundSharing());
}

/** When the app loads. Does nothing on the web. */
export function clearLeftoverSharing(): void {
  if (!isNativeApp) return;
  void import('./backgroundSharing').then((native) => native.clearLeftoverSharing());
}
