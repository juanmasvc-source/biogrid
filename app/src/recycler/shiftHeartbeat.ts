/** Our native plugin (ShiftHeartbeatPlugin.java, ADR-0007). */
import { registerPlugin, type PluginListenerHandle } from '@capacitor/core';

export interface Beat {
  latitude?: number;
  longitude?: number;
  problem?: 'denied' | 'unavailable';
  /** When Android sent it, and whether the app was hidden then (diagnostics). */
  at?: number;
  hidden?: boolean;
}

/** Counted in Android while the app was hidden. Times in epoch ms, 0 if never. */
export interface NativeDiagnostics {
  since: number;
  hiddenMs: number;
  shownAt: number;
  ticks: number;
  lastTickAt: number;
  fixes: number;
  lastFixAt: number;
  /** Reason code to count. */
  failures: Record<string, number>;
  lastFailureAt: number;
  android: string;
  webView: string;
  batterySaver: boolean;
  batteryUnrestricted: boolean;
}

interface ShiftHeartbeatPlugin {
  prepare(): Promise<{ location: boolean; notifications: boolean }>;
  start(options: { intervalMs: number }): Promise<void>;
  stop(): Promise<{ wasRunning: boolean }>;
  addListener(name: 'beat', listener: (beat: Beat) => void): Promise<PluginListenerHandle>;
  diagnostics(): Promise<NativeDiagnostics>;
  resetDiagnostics(): Promise<void>;
}

export const Heartbeat = registerPlugin<ShiftHeartbeatPlugin>('ShiftHeartbeat');
