import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import type { Database } from './database.types';
import { withDeadline } from './deadlineFetch';
import { isNativeApp } from './platform';

const rawUrl =
  typeof import.meta.env.VITE_SUPABASE_URL === 'string'
    ? import.meta.env.VITE_SUPABASE_URL.trim()
    : '';

const rawAnonKey =
  typeof import.meta.env.VITE_SUPABASE_ANON_KEY === 'string'
    ? import.meta.env.VITE_SUPABASE_ANON_KEY.trim()
    : '';

function isHttpUrl(value: string): boolean {
  if (!value) return false;
  try {
    const parsed = new URL(value);
    return parsed.protocol === 'https:' || parsed.protocol === 'http:';
  } catch {
    return false;
  }
}

export const envStatus = {
  hasUrl: rawUrl.length > 0,
  hasValidUrl: isHttpUrl(rawUrl),
  hasAnonKey: rawAnonKey.length > 0,
  isConfigured: isHttpUrl(rawUrl) && rawAnonKey.length > 0,
} as const;

export const supabase: SupabaseClient<Database> | null = envStatus.isConfigured
  ? createClient<Database>(
      rawUrl,
      rawAnonKey,
      isNativeApp
        ? { global: { fetch: withDeadline((input, init) => fetch(input, init), 20_000) } }
        : undefined,
    )
  : null;

export type ReachabilityResult =
  | { state: 'not_configured'; detail: string }
  | { state: 'online'; detail: string }
  | { state: 'error'; detail: string };

export async function checkSupabaseConnection(): Promise<ReachabilityResult> {
  if (!envStatus.hasUrl || !envStatus.hasAnonKey) {
    return {
      state: 'not_configured',
      detail: 'Environment variables are not configured yet.',
    };
  }

  if (!envStatus.hasValidUrl || !supabase) {
    return {
      state: 'error',
      detail: 'VITE_SUPABASE_URL is not a valid HTTP/HTTPS URL.',
    };
  }

  const controller = new AbortController();
  const timeoutId = window.setTimeout(() => controller.abort(), 8000);

  try {
    const endpoint = `${rawUrl.replace(/\/+$/, '')}/auth/v1/settings`;
    const response = await fetch(endpoint, {
      method: 'GET',
      headers: {
        apikey: rawAnonKey,
      },
      signal: controller.signal,
    });

    if (response.ok) {
      return {
        state: 'online',
        detail: `Supabase server responded (HTTP ${response.status}).`,
      };
    }

    return {
      state: 'error',
      detail: `Server responded with HTTP ${response.status} (verify project URL and anon key).`,
    };
  } catch (err) {
    const isTimeout = err instanceof DOMException && err.name === 'AbortError';
    return {
      state: 'error',
      detail: isTimeout
        ? 'Connection timed out after 8 seconds.'
        : 'Network request failed (verify connectivity, project status, or URL).',
    };
  } finally {
    window.clearTimeout(timeoutId);
  }
}
