# ADR-0004: Frontend Hosting on Cloudflare Workers Static Assets

- **Status:** Accepted (hosting chosen by the maintainer on 2026-12-23)
- **Date:** 2026-12-23
- **Deployed:** confirmed by the maintainer on 2026-12-28, against `biogrid-dev`. Location, offers, and the camera QR scan worked on a real Android phone with the installed app. iPhone not tested.

## Context

The PWA ran only on the maintainer's computer. Camera, location, installation, and later Web Push (`GAP-025`) need HTTPS, and trials on real phones need a public address. The app is a set of static files that talks to Supabase directly (`ADR-0001`).

## Decision

1. **Cloudflare Workers with static assets**, no Worker script, deployed from GitHub by Workers Builds with `app/` as root directory. Steps in [DEPLOY.md](../DEPLOY.md).
2. **The first deployment points to `biogrid-dev`.** The Supabase URL and anon key are build variables typed in the dashboard; the repository contains only their names.
3. **Pinned build tools:** Node in `app/.nvmrc`, npm in `packageManager`, and Wrangler in the deploy command, so no dependency is added to the app.
4. **Updates are offered, not forced.** The service worker changes from `autoUpdate` to `prompt`: a new version waits until the person taps "Actualizar". Open apps also look for updates by themselves.
5. **Security headers** in `app/public/_headers`, with a Content Security Policy limited to the app and `*.supabase.co`.

## Alternatives Considered

- **Other static hosts:** not compared in depth; the maintainer chose Cloudflare.
- **Keeping `autoUpdate`:** the new service worker deleted the old files while the old page was still open, so opening the QR reader after a deployment could fail. Reloading by itself could interrupt a 30-second offer or lose a typed weight.
- **Long cache for `/assets/*`:** faster in theory, but the service worker already stores those files, and a missing file answered with `index.html` could stay cached.

## Consequences

- Every push to `main` deploys, so `main` must always work with the migrations already applied.
- Someone who ignores the notice stays on the old version until they close the app.
- New external services must be added to the Content Security Policy.
- Published builds use the real GPS: phone trials need a test bin nearby, set by hand in `biogrid-dev`.
- Cloudflare sees visitors' IP addresses and requested pages. Supabase traffic does not pass through this Worker.
- **Open:** a separate address for production, a custom domain, and observability.
