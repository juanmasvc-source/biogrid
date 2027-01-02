# ARCHITECTURE.md — BioGrid Domain & System Architecture

> **Stack status:** MVP technology stack accepted in [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (React + Vite + TypeScript PWA + Supabase; approved 2026-12-12). Remaining open architectural items are tracked in Section 5.

---

## 1. System Scope & Four User Roles

BioGrid coordinates a circular waste-to-energy chain through a single geolocation-based dispatch platform (**BioGrid App**) serving four operational roles:

| Role | Primary Responsibilities in the App | Physical / Operational Context |
| --- | --- | --- |
| **Kitchen (Generator)** | Select bin, report tiered fill level (`50%`, `75%`, `80%–90%`), complete one-tap contamination check (no plastic, glass, or metal), release pickup request, view pickup status and bin QR code. | Commercial kitchens, cafeterias, food courts, and university gastronomy kitchens using exclusive green bins with visual signage. |
| **Recycler (Collector)** | View nearby bin fill levels on map for route planning, receive timed proximity pickup alerts, accept or decline within time limit, perform visual surface check on arrival, scan bin QR code to record custody. | Base recyclers operating cargo tricycles or light vehicles. |
| **Plant (Operator)** | View arriving batches, scan/match QR and record exact weight on the centralized industrial scale, monitor daily digester feed vs. target (`500 kg/day` pilot target), send advance clean-gas availability notices, and trigger clean-gas dispatch. | Co-located anaerobic digestion, H₂S/moisture purification, and low-pressure storage facility. |
| **Distributor (Clean-Gas Delivery)** | View advance gas availability notices, receive timed proximity alerts (distinct sound + pop-up) when gas is ready, accept or decline within time limit, and log delivery to end customer. | Local gas distributors/providers. *(Note: activates only after regulatory authorization; Pilot uses low-pressure piped delivery `≤500 kPa`, NTE INEN 2260 `[28]`.)* |

> **Admin/Dispatcher:** future role (`GAP-002`, `GAP-009`) for handling exhausted-queue escalation fallbacks, account onboarding/RBAC administration, and dispute review.

---

## 2. Mapping the Eight Operational Stages

| Stage | Name | Domain Boundary | Primary Role(s) |
| --- | --- | --- | --- |
| **1** | Separation at Source | Physical (green bins + visual signage) | Kitchen |
| **2** | Tiered Fill Tracking & Quality Validation | BioGrid App — Generator Module | Kitchen |
| **3** | Geolocation Dispatch | BioGrid App — Collection Dispatch Engine | System -> Recycler |
| **4** | Visual Verification & QR Pickup | Physical + BioGrid App — Custody Scan | Recycler |
| **5** | Centralized Reception & Weighing at Plant | Physical (industrial scale) + BioGrid App — Plant Module | Plant (+ Recycler handoff) |
| **6** | Anaerobic Biodigestion | Physical process (CH₄ + *biol*) | Plant |
| **7** | On-Site Purification & Conditioning | Physical process (co-located, piped; H₂S & moisture removal; safety study pending `GAP-020`) | Plant |
| **8** | Smart Commercial Distribution | Pilot: low-pressure piped delivery (`≤500 kPa`). Post-authorization: BioGrid App — Clean Gas Dispatch Module | Plant -> Distributor -> Commercial Buyer |

---

## 3. Core Domain State Lifecycles

The BioGrid dispatch engine reuses the same **proximity-ranked, timer-bounded accept/decline/escalate** pattern for both inbound waste pickup (Stage 3) and outbound clean-gas distribution (Stage 8).

### 3.1 Bin (Container) Lifecycle

```mermaid
stateDiagram-v2
    state "Expired_Unaccepted (on the plant screen, 0018)" as Expired_Unaccepted
    state "Rejected_Contaminated (kitchen must confirm again)" as Rejected_Contaminated

    [*] --> Filling_0: Bin registered or emptied
    Filling_0 --> Filling_50: Kitchen reports 50 percent
    Filling_50 --> Filling_75: Kitchen reports 75 percent
    Filling_75 --> Ready_80_90: Kitchen reports 80 to 90 percent and one-tap clean check
    Ready_80_90 --> Pickup_Requested: Dispatch queue created
    Pickup_Requested --> Assigned: Recycler accepts within timer
    Pickup_Requested --> Expired_Unaccepted: All candidates declined or timed out
    Expired_Unaccepted --> Pickup_Requested: Kitchen asks again
    Expired_Unaccepted --> Filling_0: Emptied by hand
    Assigned --> Collected: Recycler passes visual check and scans QR
    Assigned --> Rejected_Contaminated: Visual check fails
    Rejected_Contaminated --> Ready_80_90: Kitchen corrects it and confirms again
    Collected --> Filling_0: Bin emptied or swapped (GAP-006)
```

### 3.2 Pickup Request Lifecycle (Stage 3)

```mermaid
stateDiagram-v2
    state "Expired (kitchen may ask again)" as Expired
    state "Rejected at pickup (kitchen may ask again after confirming)" as Rejected

    [*] --> Offered: Nearest free recycler (60 s)
    [*] --> Waiting: Every eligible recycler is busy
    [*] --> Expired: Nobody eligible
    Offered --> Accepted: Recycler accepts in time (2 h to collect)
    Offered --> Offered: Declined, timed out, or shift ended
    Offered --> Waiting: Nobody else is free
    Offered --> Expired: Nobody else eligible, or 5 offers in the round
    Waiting --> Offered: A recycler becomes free
    Waiting --> Expired: 10 minutes, or nobody eligible
    Accepted --> Collected: QR scanned before the deadline
    Accepted --> Offered: Released or overdue (new round, other recycler)
    Accepted --> Waiting: Released or overdue, everyone busy
    Accepted --> Rejected: Contamination (0017)
    Offered --> Cancelled: Kitchen cancels
    Waiting --> Cancelled: Kitchen cancels
```

`Offered` and `Waiting` are both `pending_offer` in the database; `Waiting` has no pending offer and `wait_started_at` set. The waiting queue, the deadline, and the release come from `0012` (`ADR-0003`, `Accepted`). Every case is listed in [TEST-MATRIX.md](TEST-MATRIX.md).

### 3.3 Waste Batch / QR Traceability Lifecycle (Stages 4–6)

```mermaid
stateDiagram-v2
    state "Disputed_Contaminated (open design, GAP-003)" as Disputed_Contaminated

    [*] --> In_Transit: QR scanned at pickup (origin, collector, timestamp)
    In_Transit --> Arrived_At_Plant: Delivered to plant entrance
    Arrived_At_Plant --> Weighed: Industrial scale mass linked to QR (tare TBD, GAP-010)
    Arrived_At_Plant --> Disputed_Contaminated: Contamination found at plant
    Weighed --> Fed_To_Digester: Loaded into digester (counts toward daily feed)
```

### 3.4 Clean Gas Batch & Distribution Lifecycle (Stage 8)

```mermaid
stateDiagram-v2
    state "Expired_Offer (terminal until design, GAP-002)" as Expired_Offer

    [*] --> Announced_ETA: Plant sends advance notice (estimated volume and ETA)
    Announced_ETA --> Ready_For_Dispatch: Gas conditioned and verified (safety checks TBD, GAP-020)
    Ready_For_Dispatch --> Piped_Delivery_Logged: Pilot mode (low-pressure pipe max 500 kPa, GAP-005)
    Ready_For_Dispatch --> Pending_Distributor_Offer: Post-authorization mode (individual or grouped, GAP-005)
    Pending_Distributor_Offer --> Accepted_By_Distributor: Distributor accepts within timer
    Pending_Distributor_Offer --> Escalated_Distributor: Declined or timed out to next closest
    Escalated_Distributor --> Pending_Distributor_Offer: Next candidate exists
    Escalated_Distributor --> Expired_Offer: Queue exhausted
    Accepted_By_Distributor --> Delivered: Delivery logged to commercial buyer
```

---

## 4. Reference Prototype Limitations (Why It Is Not the Product Base)

A local browser-only prototype (`inputs/index.html`, gitignored and excluded from this repository) was used solely to illustrate the 4-role user flow. It cannot serve as the production codebase because:

1. **Single-browser state only:** Persists data in browser `localStorage`; there is no multi-user backend or real-time synchronization between devices (`GAP-007`).
2. **No authentication or authorization:** Any user can switch freely between Kitchen, Recycler, Plant, and Distributor views (`GAP-009`).
3. **Simulated actors & schematic map:** Uses hardcoded kitchens, invented distances on a static `400×300` SVG map, and simulated auto-accept timers instead of real GPS and live availability (`GAP-004`, `GAP-007`, `GAP-021`).
4. **No background/push alerts or offline resilience:** Alerts depend on an open browser tab with `setInterval` and Web Audio API; no push notifications or offline sync queue (`GAP-007`, `GAP-008`).
5. **Missing operational edge cases:** No notification to the team after the candidate queue is exhausted (`GAP-002`; the plant screen lists the cases, `ADR-0011`), no photo, plant rejection, or dispute flow for contamination (`GAP-003`; rejection at pickup is in `ADR-0010`), no bin tare weight or scale integration (`GAP-010`), no multi-bin route capacity (`GAP-004`), and no group-split gas dispatch (`GAP-005`).

---

## 5. MVP Technology Architecture (`ADR-0001`) & Open Items

The core MVP stack was accepted in [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (2026-12-12):

- **Client platform:** Progressive Web App (PWA) built with **React + Vite + TypeScript** (installable from browser), also packed as a native Android app with **Capacitor** ([ADR-0005](decisions/ADR-0005-native-android-app-capacitor.md), `GAP-025`).
- **Backend & API layer:** **Supabase** managed platform (**Edge Functions** for dispatch logic, escalation, and server-side secrets; **`us-west-2` (Oregon, USA)** region — data stored outside Ecuador, covered by `GAP-021` informed consent for MVP/Field test and to be reviewed before Pilot).
- **Database & geospatial indexing:** **Supabase Postgres + PostGIS** for bins, pickup/gas requests, QR batches, weights, and proximity queries.
- **Real-time dispatch & server-authoritative timers:** **Supabase Realtime** for live state sync; each offer stores `expires_at` in Postgres; escalation runs via a scheduled `pg_cron` job every 10 s (`0005`) backed up by an idempotent client-triggered call; the server always decides authoritative state.
- **Offline resilience:** Local client retry queue for fill updates and QR scans synced when connectivity returns (`lib/outbox.ts`, `0019`, [ADR-0012](decisions/ADR-0012-offline-queue.md), `Proposed`; not applied yet); server remains source of truth (`GAP-008`).
- **Push notifications & alerts:** in-app sound and vibration, and **Firebase Cloud Messaging** in the Android app ([ADR-0008](decisions/ADR-0008-offer-push-notifications.md), `Accepted`, passed on a real phone on 2027-01-01). Path: trigger on `pickup_offers` (`0016`) → `pg_net` → Edge Function `offer-push` → FCM → `OfferMessagingService`, which shows and removes the notification without JavaScript. `app/src/push/` only registers the phone. Scenarios: `docs/TEST-MATRIX.md`, section 10. Web Push is no longer planned.
- **Authentication, RBAC & geolocation privacy:** **Supabase Auth** with mandatory **Row Level Security (RLS)** on every table; location captured only while on shift; proximity queries never expose a recycler's exact position to other roles (approximate distance only until acceptance, `GAP-021`).
- **Location freshness risk:** a PWA in the background may stop reporting location. Dispatch therefore ignores recycler locations older than `public.location_max_age()` (15 min in `0004`; 3 min from `0011`); see the risk table in `ADR-0001`.
- **Frontend hosting (`ADR-0004`, deployed):** static assets on **Cloudflare Workers** (`app/wrangler.jsonc`, `app/public/_headers`), built from `main` by Workers Builds. The current deployment uses `biogrid-dev`. Steps in [DEPLOY.md](DEPLOY.md).
- **Scheduled jobs (`0005`, applied 2026-12-14):** `pg_cron` runs `process_expired_offers()` every 10 seconds (Supabase supports 1–59 second schedules on Postgres 15.1.1.61 or later) and `purge_stale_recycler_locations()` hourly. `0008` (applied 2026-12-15) adds a daily job that deletes `cron.job_run_details` rows older than 7 days; it does nothing where `pg_cron` is not installed.
- **Android app (`ADR-0005`, part 1):** Capacitor 9 project in `app/android/`, configured by `app/capacitor.config.ts`. It packs the output of `npm run build:native` (the same app without a service worker, so the "Actualizar" notice never appears) and serves it inside the app from `https://localhost`. The manifest declares camera, location and vibration; Capacitor asks for camera and location when the web code first uses them. `.github/workflows/android-apk.yml` compiles a debug APK against `biogrid-dev` and signs it with a fixed key when its secrets exist ([DEPLOY.md](DEPLOY.md), sections 8 and 10; `ADR-0009`). Tried on one Android phone by the maintainer (2026-12-28); see `docs/TEST-MATRIX.md`, trial 10.
- **Background location (`ADR-0005`, part 2; [ADR-0007](decisions/ADR-0007-android-background-location.md); `Accepted`, passed on a real phone on 2026-12-29):** while on shift, our foreground service `ShiftLocationService` asks for the position every 30 s and sends it with native HTTP to `report_location()` (`0015`), using a token that lasts one shift and exists only in native memory. No JavaScript takes part: Android stops the web view's timers about a minute after the app is hidden. `recycler/backgroundSharing.ts` only starts and stops the service and shows its status. Only `--mode native` builds carry this code. Scenarios: `docs/TEST-MATRIX.md`, section 9.

### App Structure (`app/`)

```text
app/src/
  App.tsx          Routes: /login, /cocina, /recicladora, /planta, /conexion (diagnostics)
  assets/          App-size copy of the logo
  auth/            Session and profile context, role -> route mapping, route guard
  components/      Shared UI (brand bar with sign-out, message screen)
  kitchen/         Kitchen feature: rules, Supabase calls, data hook, bin card
  lib/             Supabase client and hand-written database types
  pages/           One component per full screen
  plant/           Plant feature: arriving batches, weighing rules, weighing form
  recycler/        Recycler feature: shift and location, offers, accepted pickups, QR collection
```

- **One folder per role feature.** Screens call Supabase only through their feature's API module (`kitchen/kitchenApi.ts`), which turns errors into plain Spanish messages. Business rules (`kitchen/pickupRules.ts`) are pure functions with tests next to them (`*.test.ts`).
- **Types:** `lib/database.types.ts` is written by hand from the migrations and lists only the columns clients may write. Update it with every schema change.
- **Route guards are navigation only.** RLS and the RPC role guards enforce access on the server.
- **App versions (`components/UpdateNotice.tsx`, `lib/appUpdate.ts`):** the service worker keeps the open version complete until the person taps "Actualizar". The app looks for a new version when opened, when shown again, and every 30 minutes.
- **Live updates:** `0009` publishes `bins` and `pickup_requests` to Realtime, and `0010` adds `pickup_offers`. The app treats an event only as a signal to re-read the columns it shows. It also polls: every 15 seconds on the kitchen screen and every 5 seconds on the recycler screen while on shift; the shift itself is re-read every 30 seconds.
- **Clean confirmation:** reporting a different fill level clears `clean_confirmed`, and both controls are locked while a request is active. This is an app rule; the database does not enforce it.
- **Shift and location (`recycler/useShift.ts`):** the recycler reads why the location is used before the browser asks for permission. While on shift with the app open, the web app sends the position every 60 seconds and when it becomes visible again (the Android app: see background location above). Ending the shift stops the reports, and the `0003` trigger deletes the row. The app does not send a time: from `0011` the server stamps `updated_at`, so the app needs `0011` to keep a location fresh. Signing out first tries to end the shift (up to 5 seconds) and then signs out even if that fails. Coordinates are never logged or shown.
- **Development location:** `VITE_DEV_FAKE_LOCATION` replaces the GPS only when `import.meta.env.DEV` is true. Production builds drop that code and do not contain the value.
- **Offers (`recycler/useRecyclerWork.ts`):** `get_my_pending_offer()` returns only the deadline, rounded distance, and zone. The countdown corrects the device clock with `server_time()` and is display only; `accept_offer` and `decline_offer` decide. One second after an offer runs out, the app calls `process_expired_offers()` as a fallback for the cron job. While an offer is open, one chime and a long vibration repeat every 3 seconds (`recycler/offerAlert.ts`). They stop at the tap that answers, ends the shift, or signs out, and when the offer expires, disappears, or the screen closes. On shift, `recycler/AlertUnlock.tsx` shows "Activar sonido y vibración" while the browser still blocks them, and an open offer rings as soon as they are allowed. Browsers allow sound only after a tap, so it is enabled when the shift is turned on, and after a reload it starts by itself if the browser allows it, or else at the first tap.
- **Who decides the shift (`0014`, `ADR-0006`):** the server. It ends a shift without a location for 10 minutes and declines its pending offer; an accepted pickup stays. The screen calls `sync_shift()` when it opens, on return to the foreground, when the connection comes back, and every 30 seconds, and shows a stored "on" only after that answer. A password sign-in ends the shift before the profile is read (`auth/AuthProvider.tsx`). A shift belongs to the login session that turned it on. This app version needs `0014`.
- **Sweep from the app (`lib/dispatchSweep.ts`):** the kitchen screen with an active request, and the recycler screen on shift or with a pickup, call `process_expired_offers()` at once and every 10 seconds. `biogrid-dev` depends on this because it has no cron job; in production it only backs up the job.
- **Accepted pickup (`0012`):** the recycler sees the time limit and a warning in the last 30 minutes, and can release it with "No puedo recoger". Ending the shift or signing out with a pickup asks whether to keep or release it (`recycler/leaveShift.ts`): the shift ends first, then the release, then the sign-out, and a failed release stops the sign-out. A kept pickup is still followed and can be collected off shift. This app version needs `0012` and `0013`, applied in `biogrid-dev` and in production.
- **Unattended pickups (`0018`, `ADR-0011`, `Accepted`; applied in `biogrid-dev` and production):** the plant screen shows `plant/UnattendedPickups.tsx`, fed only by `get_unattended_pickups()` every 15 s, with its own error so that it never blocks weighing. It also runs the sweep. The kitchen reads that nobody could collect the request and gets the button "Volver a pedir".
- **Contamination rejection (`0017`, `ADR-0010`, `Accepted`; applied in `biogrid-dev` and production):** with an accepted pickup, `recycler/RejectPickupCard.tsx` asks for a reason and an optional detail, then to confirm, and calls `reject_pickup()`. The request closes without a batch and the bin loses its clean confirmation. The kitchen screen shows the reason and the detail. The reasons and their texts are in `lib/contamination.ts`. This app version needs `0017`: the kitchen screen reads its columns.
- **Weak signal (`0019`, `ADR-0012`, `Proposed`; not applied yet):** `lib/outbox.ts` holds one list per user in `localStorage`, and `lib/useOutbox.ts` sends it while the kitchen or recycler screen is open. Bin changes go to `save_bin_state()` with the version that the kitchen saw; QR codes go to `collect_pickup()` with their pickup. Both can be repeated. `lib/sendOutcome.ts` decides what keeps a send and what ends it, and `components/OutboxNotice.tsx` shows both. Everything else is sent once and never kept (`lib/requestErrors.ts`). This app version needs `0019`.
- **Map link:** after acceptance, "Abrir en el mapa" opens Google Maps in a new tab with the bin coordinates in the URL. There is no embedded map and no API key, but Google receives the bin location (not the recycler's).
- **QR collection (`recycler/QrPickupCard.tsx`, `recycler/qrRules.ts`):** the "Recoger con QR" card appears only while the recycler has an accepted pickup. Before the browser asks for the camera, the recycler reads what it is used for. `qr-scanner` is loaded only when the camera opens, decodes frames in memory and stores no images; the camera is switched off after the first read, on cancel, when the app goes to the background, and when the card leaves the screen. A manual field accepts the code typed by hand. The app does not check the code: the text goes as read to the queue (`lib/outbox.ts`), which sends it to `collect_pickup` with its pickup, one send at a time. After success the app shows "Recolección registrada" and returns to the normal shift view. The camera needs HTTPS or `localhost`.
- **Plant weighing (`plant/`, `/planta`):** the plant reads `in_transit` batches (oldest pickup first) and those with `arrived_at` since the device's local midnight ("Pesados hoy"). It shows only what `batches_plant_select`, `pickup_requests_plant_select` and `bins_plant_arriving_select` allow: bin label, batch QR code, pickup time and, after weighing, the net weight. The kitchen's organization name is **not** shown: the plant may read only its own organization. Each batch has a form for gross and tare weight in kg (comma or dot; at most 2 decimals; blank tare is sent as `NULL`, so net = gross). The pure rules in `plant/weighingRules.ts` check gross > 0 and 0 <= tare <= gross and show the net weight; a confirmation step ("Confirmar peso: X kg neto") comes before sending, because weighing cannot be repeated. The app only calls `receive_batch` and shows its answer: `55000` already weighed, `22023`/`22003` invalid values, `P0002` batch not found, `42501` no permission, plus offline and expired-session messages. `singleFlight` (`lib/singleFlight.ts`, shared with QR collection) sends one weighing at a time. On success the batch moves to "Pesados hoy" at once and the list is re-read. **Updates:** every 15 seconds, plus Realtime on `pickup_requests` as a signal: `batches` is not in the Realtime publication, but a request turns `collected` in the same transaction that creates its batch. Weights and ids are never logged.
- **Alerts outside the app (`GAP-025`, `ADR-0008`):** in the web app, offers appear, sound, and vibrate only while the recycler screen is open. In the Android app they are also notified while minimized or locked, and for about 3 minutes after closing it, until the last location is too old (passed on one phone on 2027-01-01). iPhones do not support vibration from web apps.

### Still Open (Pre-Scaffold / Follow-up ADRs)
- **CI/CD checks & observability:** Open. Hosting is decided (`ADR-0004`), but a push deploys without running the tests; a separate production address and a custom domain are also open.
- **Map tile provider & geocoding:** Open (must minimize data usage and avoid leaking credentials).
- **Detailed RBAC/RLS schema & location-privacy policy:** Initial schema, explicit grants, RLS policies (`docs/RLS-matrix.md`), and `ADR-0002` (`Status: Accepted` on 2026-12-13); migrations `0001`–`0018` applied in `biogrid-dev` and production (`0005` only in production) (`GAP-009`, `GAP-021`).
- **Operational edge-case designs:** Notifying the team when nobody accepts (`GAP-002`; the list on the plant screen is in `ADR-0011`, and waiting and release rules in `ADR-0003`) and, for contamination (`GAP-003`), the photo, the rejection at the plant, and disputes. Rejection at pickup is in `ADR-0010`.
- **Supabase free-tier pausing mitigation:** Verify current free-tier terms and document restart/upgrade plan before field tests.
