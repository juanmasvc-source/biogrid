/** Our native plugin (ShiftLocationPlugin.java, ADR-0007). It never returns a position. */
import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';

/** `ended`: the server says that the shift is over, and the service has stopped. */
export type NativeStatus = 'shared' | 'send_failed' | 'denied' | 'unavailable' | 'ended';

interface ShiftLocationPlugin {
  prepare(): Promise<{ location: boolean; notifications: boolean }>;
  /** The access token is used once, to ask for the report token of the shift. */
  start(options: { url: string; anonKey: string; accessToken: string }): Promise<void>;
  stop(): Promise<void>;
  addListener(
    name: 'status',
    listener: (event: { status: NativeStatus }) => void,
  ): Promise<PluginListenerHandle>;
}

export const ShiftLocation = registerPlugin<ShiftLocationPlugin>('ShiftLocation');
