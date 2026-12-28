# ADR-0001: MVP Technology Stack

- **Status:** Accepted, approved by the maintainer on 2026-12-12
- **Date:** 2026-12-12
- **Amended by:** [ADR-0005](ADR-0005-native-android-app-capacitor.md) (2026-12-28): a native Android app with Capacitor and FCM replaces Web Push.

## Context

The MVP (Dec 2026–Jan 2027) must replace the browser-only reference prototype with a real multi-user system that a small student team can build, demo live, and run in a 2–3 kitchen field test in Quito. The stack must address these open gaps:

- `GAP-007`: real-time multi-user state, live map, and alerts (the prototype uses `localStorage` in one browser).
- `GAP-008`: weak or intermittent mobile data in kitchens and on recycler routes.
- `GAP-009`: authentication and role-based access for Kitchen, Recycler, Plant, and Distributor.
- `GAP-021`: geolocation privacy (shift-only capture, minimal retention, consent).
- `GAP-025`: recyclers may use low/mid-end Android phones with limited data and storage.

The dispatch engine also needs server-authoritative accept/decline timers and escalation (`GAP-002`), so timers cannot depend on an open browser tab.

## Decision

Adopt the following stack for the MVP:

- **Client:** Progressive Web App (PWA) built with **React + Vite + TypeScript**. Installable from the browser; no app-store release needed for field tests.
- **Backend:** **Supabase** managed platform:
  - **Postgres + PostGIS** for bins, requests, batches, and proximity queries.
  - **Supabase Auth** with **Row Level Security (RLS)** enforcing role and organization scoping on every table.
  - **Supabase Realtime** for live bin levels, dispatch offers, and batch status.
  - **Edge Functions** for dispatch logic, server-authoritative timers, and escalation.
- **Hosting region:** `us-west-2` (Oregon, USA) — actual region of the provisioned Supabase project.
- **Offline resilience:** a local retry queue on the client for fill updates and QR scans, synced when connectivity returns; the server remains the source of truth.
- **Timers:** Each offer stores its deadline (`expires_at`) in the database. Escalation to the next candidate is executed by a scheduled job (`pg_cron` or equivalent; verify whether sub-minute intervals are supported, as the acceptance window is ~30 s) with an idempotent fallback call triggered by clients. The server always decides the authoritative state; clients only display countdowns.
- **Alerts:** Web Push notifications for pickup and gas-dispatch offers.

## Alternatives Considered

1. **Flutter + Firebase:** Strong native features (background location, custom sounds) and Firestore offline sync. Rejected for the MVP: steeper learning curve for the team, app-store distribution overhead, and NoSQL makes geospatial queries and relational traceability (bin -> request -> batch -> weight) harder to model and audit.
2. **Native Android app (Kotlin):** Best device access and notification control. Rejected for the MVP: Android-only, slower to build, excludes Kitchen/Plant users on other devices, and requires installs via APK or Play Store for field tests.
3. **Next.js full-stack with another database (e.g., self-managed Postgres or a different hosted DB):** Flexible and familiar. Rejected for the MVP: the team would need to build and secure auth, realtime, and scheduled jobs separately, increasing scope and security risk before 22 Feb 2027.

## Consequences

- **Positive:** One TypeScript codebase for all four roles; relational, auditable data model with geospatial queries; built-in auth, RLS, and realtime reduce custom backend code; fast iteration and live demo via a URL.
- **Negative:** PWA device capabilities are weaker than native apps (see Risks); the project depends on a single managed provider during the MVP; data are stored outside Ecuador (`us-west-2`, Oregon), which is covered by participant informed consent (`GAP-021`) for the MVP/Field test and will be reviewed under LOPDP before the Pilot.
- **Follow-up on acceptance:** update `AGENTS.md` (stack and commands), `docs/ARCHITECTURE.md` (replace "Pending" items), and `.env.example`; open follow-up ADRs for auth/RBAC details and the location-privacy policy if needed.

## Risks and Mitigations

| Risk | Mitigation |
| --- | --- |
| **Limited background GPS in PWAs:** browsers do not provide reliable background location. | Capture location only while the app is open and the user is on shift (also supports `GAP-021`). If field tests show this blocks dispatch, wrap the PWA with **Capacitor** for native background location. |
| **Background PWAs stop reporting location:** a backgrounded or locked-screen PWA may stop sending GPS updates, so a recycler's stored location can go stale while they are still on shift. | Dispatch only considers locations updated within `public.location_max_age()` (3 min since `0011`; 15 min in `0004`); stale recyclers receive no offers instead of offers based on old positions. The client should refresh location while the app is open; if field tests show too many on-shift recyclers falling out of dispatch, revisit the window or the Capacitor wrapper (`GAP-025`). |
| **Forged or wrong device clock:** a client-sent location time could make an old location look fresh. | Since `0011` the server sets `recycler_locations.updated_at` on every write; the app no longer sends it. |
| **Tab closed without signing out:** the app cannot reliably end the shift when a tab or the app is closed, so the recycler can still be sent offers they will not see (known, pending). | Signing out ends the shift first. Otherwise offers stop once the last location is older than 3 minutes (`0011`), and unanswered offers escalate after 30 seconds. |
| **Limited push sounds:** Web Push cannot reliably play a custom alert sound, and support varies by OS and browser (e.g., iOS requires an installed PWA). | Use the system notification sound plus an in-app sound when the app is open; test on recyclers' real phones (`GAP-025`). If insufficient, wrap with **Capacitor** for native notification channels. |
| **Free-plan project pausing:** Supabase free-tier projects can be paused after a period of inactivity (verify current terms). | Keep a documented restart procedure; check project status before demos and field tests; budget a paid tier if needed for the field test. |
| **Vendor dependency:** auth, realtime, and functions are tied to Supabase. | Keep business logic in SQL and plain TypeScript modules; Supabase is open source and Postgres-based, so data and schema can be exported or self-hosted later. |
| **Public-repo security:** keys or permissive data access could leak. | The **service-role key never goes in the repository** (server-side secrets only). **RLS is mandatory on every table** (no table without policies). Only the public anon key may appear in `.env.example`, as an **empty variable**. Real `.env` files stay gitignored. |
| **Web Push VAPID key security:** leaking the private VAPID key would allow unauthorized push notifications. | The **Web Push private VAPID key is secret and never goes in the repository** (server-side secrets only). Only the **public VAPID key** may appear in `.env.example`, as an **empty variable**. |
| **Location exposure in proximity queries:** exposing exact recycler coordinates to other roles risks personal safety and privacy (`GAP-021`). | Proximity queries must **not expose a recycler's exact position** to other roles; only approximate distance is shared until the recycler accepts an offer (enforced server-side and via RLS). |
