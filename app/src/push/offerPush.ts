/** Our native plugin (OfferPushPlugin.java, ADR-0008) and how the app uses it. */
import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';
import { supabase } from '../lib/supabase';
import type { PushStatus } from './push';

interface OfferPushPlugin {
  /** The ID arrives in the `registered` event, each time it is called. */
  register(): Promise<{ canAlert: boolean }>;
  unregister(): Promise<void>;
  close(options: { offerId: string }): Promise<void>;
  addListener(
    name: 'registered',
    listener: (event: { installationId: string }) => void,
  ): Promise<PluginListenerHandle>;
}

const OfferPush = registerPlugin<OfferPushPlugin>('OfferPush');

export const RETRY_MS = 10_000;

/** Registering and unregistering with Firebase happen one after the other. */
let queue: Promise<unknown> = Promise.resolve();
function enqueue<T>(task: () => Promise<T>): Promise<T> {
  const result = queue.then(task);
  queue = result.catch(() => {});
  return result;
}

/**
 * Registers this phone for the current login session. It tries again until it
 * works, and each time the app is shown, because the person may have changed the
 * notification settings and Firebase may have changed the ID.
 */
export function startOfferPush(report: (status: PushStatus) => void): () => void {
  let stopped = false;
  let canAlert = false;
  let linked = false;
  let listener: PluginListenerHandle | null = null;

  function tell() {
    if (stopped) return;
    if (!canAlert && linked) report('blocked');
    else report(linked ? 'ready' : 'failed');
  }

  async function link(installationId: string) {
    if (stopped || !supabase) return;
    const { data, error } = await supabase.rpc('register_push_device', {
      p_installation_id: installationId,
    });
    // A failed renewal does not undo an earlier one.
    linked = linked || (!error && data);
    tell();
  }

  const register = () =>
    enqueue(async () => {
      if (stopped) return;
      listener ??= await OfferPush.addListener('registered', (event) => {
        void link(event.installationId);
      });
      if (stopped) return;
      ({ canAlert } = await OfferPush.register());
      if (linked) tell();
    }).catch(tell);

  const retry = () => {
    if (!linked || !canAlert) void register();
  };
  const onVisible = () => {
    if (document.visibilityState === 'visible') void register();
  };
  void register();
  const timer = window.setInterval(retry, RETRY_MS);
  document.addEventListener('visibilitychange', onVisible);

  return () => {
    stopped = true;
    window.clearInterval(timer);
    document.removeEventListener('visibilitychange', onVisible);
    void enqueue(async () => listener?.remove());
  };
}

/** False when Firebase could not be told. */
export function unregisterPhone(): Promise<boolean> {
  return enqueue(() => OfferPush.unregister()).then(
    () => true,
    () => false,
  );
}

export function closeNotification(offerId: string): void {
  void OfferPush.close({ offerId }).catch(() => {});
}
