import { defineConfig } from 'vitest/config';
import react from '@vitejs/plugin-react';
import { VitePWA } from 'vite-plugin-pwa';

export default defineConfig({
  // Tests never see app/.env.local, so they cannot reach a Supabase project.
  test: {
    env: { VITE_SUPABASE_URL: '', VITE_SUPABASE_ANON_KEY: '', VITE_DEV_FAKE_LOCATION: '' },
  },
  plugins: [
    react(),
    VitePWA({
      // The open page keeps its cached files until the person accepts the new
      // version (components/UpdateNotice.tsx).
      registerType: 'prompt',
      workbox: { clientsClaim: true },
      includeAssets: ['icon.svg'],
      manifest: {
        name: 'BioGrid',
        short_name: 'BioGrid',
        description: 'Geolocation-based organic waste and clean gas dispatch',
        theme_color: '#0f8a4c',
        background_color: '#0b120e',
        display: 'standalone',
        icons: [
          {
            src: 'icon.svg',
            sizes: 'any',
            type: 'image/svg+xml',
            purpose: 'any maskable',
          },
        ],
      },
    }),
  ],
});
