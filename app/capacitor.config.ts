import type { CapacitorConfig } from '@capacitor/cli';

/** Native Android shell (ADR-0005). The web deployment does not read this file. */
const config: CapacitorConfig = {
  appId: 'com.gridmakers.biogrid',
  appName: 'BioGrid',
  // Built by `npm run build:native`: same app, without the service worker.
  webDir: 'dist',
  // In a debug APK the bridge would write every plugin call to the device log,
  // including the access token that starts location sharing (ADR-0007).
  loggingBehavior: 'none',
};

export default config;
