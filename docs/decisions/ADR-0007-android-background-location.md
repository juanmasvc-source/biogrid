# ADR-0007: Background Location in the Android App

- **Status:** Proposed
- **Date:** 2026-12-29
- **Implements:** [ADR-0005](ADR-0005-native-android-app-capacitor.md), part 2

## Context

The server ignores a recycler's location after 3 minutes and ends the shift after 10 (`0011`, `0014`). A web page, and the Android app until now, stops reporting when minimized or when the screen is off. The maintainer asked for a free, open-source Capacitor 9 plugin; sharing only during an active shift; a persistent notification in Spanish; a report at least every 60 s even when the phone lies still; uploads that go on after 5 minutes in the background; no coordinates in logs or on screen; no database changes; and the web app unchanged.

Related gaps: `GAP-021`, `GAP-025`.

## Decision

1. **Plugin: `@capacitor-community/background-geolocation` 2.0.1** (MIT, Capacitor 9). It runs the foreground service and its notification. Versions and source code of both candidates were read on 2026-12-29.
2. **A small native plugin of our own, `ShiftHeartbeat`** (`app/android/app/src/main/java/com/gridmakers/biogrid/`), for what neither candidate guarantees:
   - every **30 s** it asks Android's fused provider for the current position (at most 30 s old, 20 s to obtain it), so reports do not depend on movement or on web view timers;
   - it holds a partial **wake lock** while sharing, so this happens with the screen off;
   - it asks for the location and notification permissions, which the plugin does not do for notifications.
3. **The web code uploads**, through `supabase-js` with the same RLS as before. The token is renewed by the upload that needs it; `supabase-js` stops its own refresh timer while the app is hidden.
4. **`CapacitorHttp` on, `useLegacyBridge` on**, both required for uploads and updates to continue after 5 minutes in the background. Native `fetch` ignores `AbortSignal`, so requests get a 20 s deadline (`lib/deadlineFetch.ts`).
5. **`loggingBehavior: 'none'`.** With the default, a debug APK writes every plugin call to the device log, including the body of a location upload.
6. **No notification, no background sharing.** If notifications are denied or blocked, the app shares only while on screen and says so.
7. **Closing the app stops sharing.** The server then ends the shift as in `ADR-0006`.
8. **Not `ACCESS_BACKGROUND_LOCATION`.** The service starts while the app is on screen, with the "while using the app" permission.

## Alternatives Considered

- **`@capgo/background-geolocation` 9.0.2** (MPL-2.0): actively released, holds a wake lock, and can upload from native code. Not chosen: it is much larger (geofences, a boot receiver, stored native upload settings, a location log), reads GPS only unless a network fallback is enabled, and has no time-based guarantee either. Its native upload posts its own format with fixed headers, which would need a database function or Edge Function and a second holder of the session.
- **Only the chosen plugin:** it delivers updates when Android produces them. With the phone still, or in battery saving, nothing guarantees one per minute.
- **A JavaScript timer:** Android and Chromium may delay timers of a hidden page.
- **A foreground service written entirely by us:** full control, but more native code to maintain; the maintainer asked for a plugin.

## Consequences

- A recycler with the app minimized or the screen off stays eligible for offers, but **still gets no notification of an offer** (part 3, FCM). An unseen offer expires in 30 s.
- Uses more battery and data: high-accuracy location, a wake lock, and the screen's existing polling keep running during the shift. Not measured.
- Some makers' battery savers kill foreground services. Not testable without those phones.
- The plugin exports its service; our manifest sets `exported="false"`, and the APK workflow checks it.
- The privacy text in the Android app changed. It is not the signed consent that `GAP-021` asks for.
- Depends on Google Play services for location, as the plugin already does.
- Android 14 and later let the user swipe the notification away; the service goes on.
