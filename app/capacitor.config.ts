import type { CapacitorConfig } from '@capacitor/cli';

/** Native Android shell (ADR-0005). The web deployment does not read this file. */
const config: CapacitorConfig = {
  appId: 'com.gridmakers.biogrid',
  appName: 'BioGrid',
  // Built by `npm run build:native`: same app, without the service worker.
  webDir: 'dist',
};

export default config;
