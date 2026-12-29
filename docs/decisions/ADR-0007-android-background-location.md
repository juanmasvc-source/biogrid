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

## First Trial (2026-12-29): background sharing does not work

Reported by the maintainer on a real phone: with the app minimized or the screen locked, the last location keeps getting older, and on return it drops to 1 s. The notification is there. On screen, shift off, closing from recents, airplane mode, and GPS pass. **The cause is not known, and this design is not confirmed until it is.**

A temporary diagnostic (Android app only, recycler screen) counts what happens while hidden: in Android, timer ticks, positions, and failures; in JavaScript, events from the timer and from the plugin (on time or held back), and uploads by result. Counts, times, and error codes only. Remove it once the cause is fixed: `recycler/backgroundDiagnostics.ts`, `recycler/DiagnosticsCard.tsx`, and the diagnostics in `ShiftHeartbeatPlugin.java`.

Known causes of the same symptom, read on 2026-12-29. None is confirmed for this app:

| Candidate | Source | What the card would show |
| --- | --- | --- |
| The web view is suspended while the native service goes on; its events are handled all at once on return | Plugin [#89](https://github.com/capacitor-community/background-geolocation/issues/89), [#114](https://github.com/capacitor-community/background-geolocation/issues/114); Capacitor [#6234](https://github.com/ionic-team/capacitor/issues/6234) (closed in a backlog cleanup). `useLegacyBridge` fixed it for several, not for all, and we already use it. Those reports speak of about 5 minutes. [Another app](https://github.com/NewspeedyNL/PidLane/issues/228) measured it after 1 minute on Android 16 | Ticks and positions go on; the page's clock stops; events "tarde" |
| Requests from the web view are held back, not its code | Plugin [#14](https://github.com/capacitor-community/background-geolocation/issues/14). Uploads here use native HTTP | Events on time; uploads unanswered or failed |
| The service was not promoted to the foreground, so Android gives no positions | Plugin [#119](https://github.com/capacitor-community/background-geolocation/issues/119), [#153](https://github.com/capacitor-community/background-geolocation/issues/153), both fixed before 2.0.1 | Ticks, but failures instead of positions |
| The maker's battery saver stops the process | Plugin [#70](https://github.com/capacitor-community/background-geolocation/issues/70), [#152](https://github.com/capacitor-community/background-geolocation/issues/152) | Few or no ticks |

The renderer of a web view is a separate process. Some projects blame its priority while hidden, but the [Android reference](https://developer.android.com/reference/android/webkit/WebView) gives the highest priority as the default, so this is not assumed.
