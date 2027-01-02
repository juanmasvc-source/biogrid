# ADR-0007: Background Location in the Android App

- **Status:** Accepted (2026-12-29, by the maintainer, after the trial on a real phone)
- **Date:** 2026-12-29
- **Implements:** [ADR-0005](ADR-0005-native-android-app-capacitor.md), part 2

## Context

The server ignores a recycler's location after 3 minutes and ends the shift after 10 (`0011`, `0014`). A web page, and the Android app until now, stops reporting when minimized or when the screen is off. The maintainer asked for a free, open-source Capacitor 9 plugin; sharing only during an active shift; a persistent notification in Spanish; a report at least every 60 s even when the phone lies still; uploads that go on after 5 minutes in the background; no coordinates in logs or on screen; no database changes; and the web app unchanged.

Related gaps: `GAP-021`, `GAP-025`.

## Decision

This is the second design. The first one failed on a real phone; see "Trials" below.

The maintainer decided on 2026-12-29 that sending in the background must be fully native, without JavaScript.

1. **Our own foreground service, `ShiftLocationService`** (type `location`, in `app/android/app/src/main/java/com/gridmakers/biogrid/`). Every **30 s** it asks Android's fused provider for the current position (at most 30 s old, 20 s to obtain it), so a phone lying still reports too, and sends it with `HttpURLConnection`. A partial **wake lock** keeps this going with the screen off. The web code only starts it, stops it, and shows its status.
2. **A stalled request never blocks the next ones.** Each send is given up after 20 s, whatever it is waiting for.
3. **A report token per shift (`0015`)**, because native code has no login session to renew:
   - 244 random bits. The server stores only the SHA-256, one per recycler, bound to the login session that asked for it.
   - `issue_report_token()` gives one only for an active shift of the caller's session.
   - Any write to `on_shift` deletes it: shift off, stale shift, sign-out, sign-in on another device, or another device turning the shift on. It also stops working when its login session no longer exists.
   - `report_location(token, lat, lng)` is the only thing `anon` can reach. It writes the location of the token's owner and nothing else, checks ranges, stores at most one location every 10 s, and answers whether the shift goes on. If not, the service stops.
4. **The report token exists only in native memory.** The web code hands over the login's access token once; the service asks for the report token itself and then forgets the access token. Nothing is written to disk, put in an intent, or logged. After Android kills the app there is no token, so the service is not restarted.
5. **With no position** (GPS off, permission revoked), the service still asks whether the shift goes on, so it stops when the server ends it.
6. **`loggingBehavior: 'none'` stays.** With the default, a debug APK writes every plugin call to the device log, including the access token.
7. **No notification, no background sharing.** If notifications are denied or blocked, the app shares only while on screen, through `supabase-js` as on the web, and says so.
8. **Closing the app stops sharing** (`stopWithTask`). The server then ends the shift as in `ADR-0006`. If Android only discards the hidden screen, sharing goes on.
9. **Not `ACCESS_BACKGROUND_LOCATION`.** The service starts while the app is on screen, with the "while using the app" permission.

Removed with the first design: `@capacitor-community/background-geolocation`, `CapacitorHttp`, `useLegacyBridge`, the 20 s deadline for web requests (`lib/deadlineFetch.ts`), and the `ShiftHeartbeat` plugin.

## Alternatives Considered

- **The first design (built, failed):** the community plugin for the service and notification, our native timer, and uploads from the web code through `CapacitorHttp`. Android stops the web view's timers, and with them the uploads.
- **Give native code the login session:** it would need the refresh token, which rotates. Two holders would sign each other out, and that token opens the whole account; the report token only writes one location during one shift.
- **An Edge Function instead of `report_location()`:** one more thing to deploy, with a key that can do everything.
- **`@capgo/background-geolocation` 9.0.2** (MPL-2.0): actively released, holds a wake lock, and can upload from native code. Not chosen: it is much larger (geofences, a boot receiver, stored native upload settings, a location log), reads GPS only unless a network fallback is enabled, and has no time-based guarantee either. Its native upload posts its own format with fixed headers, which would need a database function or Edge Function and a second holder of the session.
- **Only a location plugin:** it delivers updates when Android produces them. With the phone still, or in battery saving, nothing guarantees one per minute.

## Consequences

- A recycler with the app minimized or the screen off stays eligible for offers, but **still gets no notification of an offer** (part 3, FCM). An unseen offer expires in 30 s.
- Uses more battery and data: high-accuracy location, a wake lock, and the screen's existing polling keep running during the shift. Not measured.
- Some makers' battery savers kill foreground services. Not testable without those phones.
- More native code of our own to maintain. The request logic (`ReportApi`) has unit tests that run in the APK workflow; the service itself can only be tried on a phone.
- **`anon` gets its first access to the database:** `USAGE` on schema `public` and `EXECUTE` on one function. `0015` refuses to apply if `anon` could reach anything else, but a future function created without `REVOKE ... FROM PUBLIC` would be open to `anon`; check `G12` would show it.
- Anyone can call `report_location()` with made-up tokens. Guessing one is not feasible and the answer is always `ended`, but the calls themselves are not limited by us.
- The new app version needs `0015`. Without it, the screen says that the location could not be sent. Applied in `biogrid-dev` on 2026-12-29, and in production (confirmed on 2027-01-02).
- If the process that draws the web page is killed while hidden, Capacitor lets the whole app close, and sharing stops with it. Not seen so far.
- The privacy text in the Android app changed. It is not the signed consent that `GAP-021` asks for.
- Depends on Google Play services for location.
- Android 14 and later let the user swipe the notification away; the service goes on.

## Trials (2026-12-29)

**First trial.** Reported by the maintainer on a real phone: with the app minimized or the screen locked, the last location kept getting older, and on return it dropped to 1 s. The notification was there. On screen, shift off, closing from recents, airplane mode, and GPS passed.

**Diagnosis.** Reported by the maintainer from the temporary diagnostic card, on Android 14, with the same result with and without battery restriction:

- The native timer, the positions, and their events in JavaScript arrived on time.
- **JavaScript timers stopped about 1 minute after the app was hidden.**
- One upload stayed unanswered until the app was opened again, 10 to 11 minutes later. Every later position was skipped because an upload was "in progress".

So neither Android's location nor the maker's battery saver was the cause. The upload, and the 20 s deadline that should have ended it, both depended on the suspended web view. The same symptom is reported in plugin [#89](https://github.com/capacitor-community/background-geolocation/issues/89) and [#114](https://github.com/capacitor-community/background-geolocation/issues/114), Capacitor [#6234](https://github.com/ionic-team/capacitor/issues/6234), and, after 1 minute, by [another app](https://github.com/NewspeedyNL/PidLane/issues/228).

**Second design: passed.** Reported by the maintainer on 2026-12-29 on a real phone, with `0015` in `biogrid-dev` (107 checks, all `PASS`): a phone locked for 10 minutes (21 of 21 uploads), minimized for more than an hour, turning the shift off, closing from recents, airplane mode, GPS off, another device, signing out, and an offer received while minimized. So Android keeps giving positions with only our request every 30 s.

Not reported, so still open: denied notifications, a shift ended by hand from the SQL editor, battery use, and other phone makers.

The temporary diagnostic (the card, `ShiftDiagnostics.java`, and the failure codes that only it used) was removed after this trial.
