/** Our native plugin (ShiftLocationPlugin.java, ADR-0007). It never returns a position. */
import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';

/** `ended`: the server says that the shift is over, and the service has stopped. */
export type NativeStatus = 'shared' | 'send_failed' | 'denied' | 'unavailable' | 'ended';

export interface Counter {
  count: number;
  /** Epoch ms, 0 if never. */
  lastAt: number;
}

/** TEMPORARY: counted in Android while the app was hidden. */
export interface NativeDiagnostics {
  /** Whether the service is sharing now. */
  sharing: boolean;
  since: number;
  hiddenMs: number;
  shownAt: number;
  ticks: Counter;
  fixes: Counter;
  noFix: Counter;
  started: Counter;
  succeeded: Counter;
  failed: Counter;
  skipped: Counter;
  /** Reason code to count. */
  fixReasons: Record<string, number>;
  sendCodes: Record<string, number>;
  slowestMs: number;
  android: string;
  webView: string;
  batterySaver: boolean;
  batteryUnrestricted: boolean;
}

interface ShiftLocationPlugin {
  prepare(): Promise<{ location: boolean; notifications: boolean }>;
  /** The access token is used once, to ask for the report token of the shift. */
  start(options: { url: string; anonKey: string; accessToken: string }): Promise<void>;
  stop(): Promise<void>;
  addListener(
    name: 'status',
    listener: (event: { status: NativeStatus }) => void,
  ): Promise<PluginListenerHandle>;
  diagnostics(): Promise<NativeDiagnostics>;
  resetDiagnostics(): Promise<void>;
}

export const ShiftLocation = registerPlugin<ShiftLocationPlugin>('ShiftLocation');
