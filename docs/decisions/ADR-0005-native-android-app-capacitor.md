# ADR-0005: Native Android App with Capacitor for Offers While the App Is Closed

- **Status:** Accepted (chosen by the maintainer on 2026-12-28)
- **Date:** 2026-12-28
- **Amends:** [ADR-0001](ADR-0001-mvp-technology-stack.md) (Web Push for alerts)
- **Amended by:** [ADR-0009](ADR-0009-fixed-apk-signature.md) (`Proposed`): fixed signing key of the APK

## Context

A recycler gets offers only while the recycler screen is open (`GAP-025`). A browser gives no reliable background location, and Web Push cannot reliably play a custom alert sound (`ADR-0001`, risks). `ADR-0001` kept a Capacitor wrapper as the contingency.

## Decision

1. **A native Android app built with Capacitor 9**, instead of Web Push. It packs the same React app; the web deployment on Cloudflare (`ADR-0004`) stays as it is.
2. **Three parts, in this order:** (1) an installable base app, (2) background location, (3) notifications with Firebase Cloud Messaging (FCM). All three exist in the repository (part 2: [ADR-0007](ADR-0007-android-background-location.md); part 3: [ADR-0008](ADR-0008-offer-push-notifications.md), passed on a phone on 2027-01-01).
3. **The Android project is committed** in `app/android/`. APKs are compiled by GitHub Actions (`.github/workflows/android-apk.yml`), so no Android SDK is needed on a developer's computer.
4. **Test builds are debug APKs that point to `biogrid-dev`**, configured by the repository's Actions variables `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`.

Implementation choices made with it (the maintainer kept the application id on 2026-12-28; the rest are for the maintainer to confirm):

- Application id `com.gridmakers.biogrid`.
- Icon (the mark) and splash screen (the full logo) come from `docs/assets/logo.jpg`, on its black background.
- The native build (`npm run build:native`) has **no service worker**: the files travel inside the APK.
- Permissions: internet, camera, approximate and precise location, and vibration. Camera and GPS are not required hardware.
- Android backup is off, so the stored session is not copied to a cloud backup.
- Minimum Android 8 (API 26), the Capacitor 9 default.

## Alternatives Considered

- **Web Push on the current PWA:** no install outside the browser, but it gives neither background location nor a reliable alert sound.
- **Native app in Kotlin:** rejected in `ADR-0001`; it would mean a second codebase.
- **A native app that loads the Cloudflare address:** it would update by itself, but would not open without a connection, and native features would be exposed to a remote page.

## Consequences

- One codebase, but a second thing to release: a change in `app/` reaches the web on push, and reaches phones only when a new APK is installed.
- The repository is public, so anyone signed in to GitHub can download the test APK and read the workflow logs, including the `biogrid-dev` URL and anon key. The web app already publishes both. A secret key must never be used.
- Debug APKs are for trials only. Distribution to real users needs a release signing key, kept outside the repository (not decided).
- iPhones are not covered; they keep using the web app.
- **Part 2** collects location with the app in the background, which changes what `ADR-0002` and the recycler screen promise ("only with the app open"). The privacy text and consent (`GAP-021`) must change with it.
- **Part 3** needs a Firebase project (an external account created by the maintainer), `google-services.json` kept out of the repository, and server-side credentials to send messages.
