/// <reference types="vite/client" />
/// <reference types="vite-plugin-pwa/client" />

interface ImportMetaEnv {
  readonly VITE_SUPABASE_URL?: string;
  readonly VITE_SUPABASE_ANON_KEY?: string;
  /** Development only; see app/.env.example. */
  readonly VITE_DEV_FAKE_LOCATION?: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
