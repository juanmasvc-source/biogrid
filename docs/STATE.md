# STATE.md — BioGrid Living Handoff State

## Resume here

**Current task, before production (2027-01-02): weak signal (`GAP-008`, `ADR-0012`, `Proposed`).** Built on the branch `feat/offline-queue`, **not merged**; `0019` is **not applied anywhere**. Checked locally: 144 SQL checks `PASS`, races and 24 sessions for 30 s, the queue with simulated faults, and 355 app tests, typecheck, lint, and build. Not tried in a browser or on a phone. In this order:
1. The maintainer applies `0019` in `biogrid-dev` and runs `run_all_checks.sql` (144 rows, all `PASS`).
2. Trial 21 (`docs/TEST-MATRIX.md`, section 13) with the app of the branch against `biogrid-dev`.
3. Accept `ADR-0012`, and only then merge. **Never merge before step 1:** `main` deploys by itself.
4. Apply `0019` in production before any app points to it.

**The rest of production (not started).** The production database (`biogrid`) has `0001`–`0018`, but no app points to it and it sends no notifications. Pending, in this order, and not to be started without the maintainer:
1. **Decide which database the production app points to**, web and Android, and at which address (a new ADR; `docs/DEPLOY.md`, section 6). Today every app uses `biogrid-dev`.
2. **Decide between a release and a debug APK** for recyclers (`ADR-0009`).
3. **Edge Function `offer-push` and its secrets in production** (`docs/DEPLOY.md`, section 9.7), with a separate Firebase project before real users.

**Real state (2027-01-02, all in `main`):**
- **Database:** `0001`–`0018` applied in production (`biogrid`, PostgreSQL 17.12) and in `biogrid-dev` (except `0005`, not needed there). In `biogrid-dev`, all 136 checks are `PASS` (confirmed by the maintainer on 2027-01-02). In production (confirmed by the maintainer on 2027-01-02), `0015` was already applied (its table and 2 functions, seen with a read-only query) and `0016`, `0017` and `0018` were applied that day with "Success". **The checks and the seed were not run in production.**
- **App:** login, kitchen, recycler (with QR collection) and plant screens, with the dispatch rules of `ADR-0003` (`Accepted`). **Deployed on Cloudflare Workers against `biogrid-dev`** (`ADR-0004`, `docs/DEPLOY.md`); every push to `main` deploys.
- **Confirmed by the maintainer in `biogrid-dev`:** two kitchens at once (one offer and the waiting notice), "No puedo recoger", overdue pickup, ending the shift and signing out with an accepted pickup (keep, release, cancel), cancelling with an open offer, and closing the tab. Also QR collection with the typed code and the plant screen.
- **Confirmed by the maintainer on a real Android phone (2026-12-28, app installed as a PWA):** GPS location, offer arrival, QR scan with the camera, and "Recogida" on the kitchen screen. The first alert sounded, but it was unpleasant and seemed like two offers, and the vibration was barely felt.
- **New offer alert (2026-12-28):** one rising chime and a long vibration, repeated every 3 seconds until the offer is answered or closes, and an "Activar sonido y vibración" button on shift while the browser still waits for a tap. The maintainer confirmed that the sound, the vibration, and the "Actualizar" notice work on a real Android phone.
- **Android app (`ADR-0005`, part 1 of 3):** the test APK (`biogrid-test-apk` artifact, 30 days, points to `biogrid-dev`) passed on the maintainer's phone on 2026-12-28: icon, sign-in, location, offer with sound and vibration, QR camera, map, Back button, and header. **Failed:** the shift turned on by itself after signing in.
- **Android part 2 (`ADR-0007`, `Accepted`): done.** While on shift, our own foreground service sends the location every 30 s with native HTTP and a token per shift (`0015`). Passed on a real phone (maintainer, 2026-12-29): a phone locked for 10 minutes (21 of 21 uploads), minimized for more than an hour, turning the shift off, closing from recents, airplane mode, GPS off, another device, signing out, and an offer received while minimized. Not reported: denied notifications, a shift ended by hand from the SQL editor, and battery use. The temporary diagnostic was removed; the APK without it has not been tried on a phone.
- **Android part 3 (`ADR-0008`, `Accepted`): done.** Push notifications of offers with FCM, and 60-second offers. Set up in `biogrid-dev`. Passed on a real phone (maintainer, 2027-01-01, a POCO with Android 14): trials 15, 16, and 17 (`docs/TEST-MATRIX.md`, section 10). Not proven: the change of sound channel in an update, and an offer without the full-screen permission. Known limit: after closing the app from recents, offers arrive for about 3 minutes only, because the location stops (`ADR-0007`).
- **Fixed APK signature (`ADR-0009`, `Accepted`): done.** The workflow signs with a key kept in Actions secrets and checks it against a public fingerprint. The maintainer created the key and has a backup outside the repository. A second build installed over the first on a real phone (trial 18, 2027-01-02). Agents must never run `scripts/new-android-signing-key.ps1` or read the folder `biogrid-signing-key`. The APK is still a debug build.
- **Contamination rejection at pickup (`GAP-003`, `ADR-0010`, `Accepted`): done.** Reason and optional detail, no batch, and a new confirmation by the kitchen (`0017`). Trial 19 passed on a phone (APK of the branch) and on the web (maintainer, 2027-01-02). Pending in `GAP-003`: photo, rejection at the plant, disputes, and how long notes are kept.
- **Unattended pickups (`GAP-002`, `ADR-0011`, `Accepted`): done.** The kitchen is told and can ask again, and the plant screen lists the case (`0018`). Trial 20 passed on a phone with the APK of the branch (maintainer, 2027-01-02). Pending in `GAP-002`: notifying the team, retry rules, and a maximum time for a full bin.
- **Shift lifecycle (`ADR-0006`, `Accepted`):** the app changes and `0014` are merged into `main`.
- **Separate review (reported by the maintainer):** on a local copy with PostgreSQL 16 and PostGIS, the 86 checks and 182,000 actions with 24 sessions passed without deadlocks or invalid states.
- **Not tested yet:** the shift fix on any device, and anything on an iPhone.
- **Extra fake users in `biogrid-dev`** (created by the maintainer): `kitchen2.dev`, `recycler2.dev`, `recycler3.dev` (`@example.invalid`).

**Next steps (in order):**
1. **Weak signal**, then **the rest of production** (see above).
2. **Signed consent** of `GAP-021`: still to be written.
3. **Trial on an iPhone** with the web app: installation, location, camera, and sound (iPhones do not vibrate).
4. Team-dependent critical-path items in `docs/GAPS.md` (user interviews, lab outreach, regulatory consultation).

**Known pending:** in the web app, a shift still ends after 10 minutes in the background. Other known limits are in `docs/TEST-MATRIX.md`, section 7, and `ADR-0007`.

**Maintainer preferences:**
- Short answers with the important points highlighted.
- One step at a time.
- Repository files in English; conversation in Spanish.
- The assistant makes the technical decisions.
- Never ask the maintainer to paste keys in the chat.

**Start-up rules:**
- Read only `AGENTS.md` and `docs/STATE.md`.
- Do not ask context questions already answered in the repo.
- Work on one branch per task.
- Never edit applied migrations (`0001`–`0018`); changes go in a new migration.

---

- **Last updated:** 2027-01-02
- **Current internal engineering phase:** **MVP (Dec 2026–Jan 2027)** — `ADR-0001` accepted (`us-west-2` Oregon); minimal PWA skeleton in `app/` pushed to `origin/main`; migrations `0001`–`0003` applied in Supabase (`2026-12-13`, `seed.sql` not loaded, open sign-up disabled); `0004_dispatch_functions.sql` and `0005_cron_jobs.sql` applied in Supabase without errors (`2026-12-14`, Postgres 17.12, 2 `pg_cron` jobs); `0006`–`0008` applied in `biogrid-dev` and production (`2026-12-15`); `0009`–`0011` applied in both (`2026-12-22`); `0012`–`0013` applied in both (`2026-12-23`); login, role routing, kitchen and recycler screens in `app/`; `ADR-0002` `Accepted` (2026-12-13); `ADR-0003` `Accepted` (2026-12-23).
- **Competition status:** GSC **Phase 1 (IGNITE)** proposal submitted on **24 November 2026**. The team advanced to Phase 2 (BUILD, until 22 Feb 2027), as confirmed by the maintainer on 2026-12-28.

---

## Completed

- **MVP — Fixed APK Signature (2027-01-02):** `ADR-0009`, signing and verification in the APK workflow, the key script, and `docs/DEPLOY.md` section 10. Trial 18 passed.
- **MVP — Android Background Location (2026-12-29):** `ADR-0007` (`Proposed`), `docs/TEST-MATRIX.md` section 9, plugin and native heartbeat. Checked: typecheck, lint, 231 tests, web and native builds; the web build carries no native code. Not tried on a phone.
- **MVP — Android Shell (2026-12-28):** `ADR-0005`; Capacitor 9 project, permissions, native build without service worker, and APK workflow. Checked: typecheck, lint, tests, web build identical to before. Compiled by GitHub Actions; not tried on a phone.
- **Foundation — Step 1 (Root & Governance):** Created `README.md`, `LICENSE` (Apache 2.0), `.gitignore` (ignoring `inputs/`, `.env*`, secrets, Firebase/Terraform/agent dirs), `.env.example`, `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`, `.github/pull_request_template.md`, and copied logo to `docs/assets/logo.jpg`.
- **Foundation — Step 2 (Agent Context & AI Transparency):** Created `AGENTS.md`, `CLAUDE.md`, `CONTEXT.md`, `docs/STATE.md`, and `docs/AI-USE.md` (Section 1 aligned strictly to GSC Phase 1 Slide 27 Declarations; Section 2 updated with Claude reference prototype/video script, Antigravity/Gemini from Foundation onward, and logged Gemini usage for logo, flow illustrations and animated clips).
- **Foundation — Step 3 (Gaps, Architecture, Roadmap & ADRs — revised 2026-12-12):**
  - `docs/GAPS.md`: 26 open gaps (17 High, 9 Medium, 0 Low); 14 `Must Advance` gaps with `Done when (Feb 2027)` criteria; accurate Ecuadorian regulatory institutions (`ARCH` fuels/hydrocarbons, `ARCONEL` electricity, `Ministerio de Ambiente y Energía (formerly MAATE)`); internal phase naming (`Foundation`, `MVP`, `Field test`, `Pilot`, `Scale`).
  - `docs/ARCHITECTURE.md`: 4 operational roles + future `Admin/Dispatcher` note, 8 stages, clean Mermaid state lifecycles, stack pending `ADR-0001`.
  - `docs/ROADMAP.md`: Restructured into Block A (`Internal Phases`, independent of competition) and Block B (`Competition Milestones`, conditional on advancing).
  - `docs/decisions/README.md` and `docs/decisions/ADR-0000-record-architecture-decisions.md` (`Status: Accepted`, approved by the maintainer on 2026-12-12).
  - Aligned Ecuadorian institution references in `CONTEXT.md` (lines 59, 113, 154–155) without altering cited regulation titles.
- **Foundation — Step 4 (Context-Freshness Rules & Workflows):** Created `.agents/rules/context-freshness.md` (with `trigger: always_on` frontmatter) and workflows `.agents/workflows/start-task.md`, `finish-task.md`, and `update-context.md`.
- **Foundation — Step 5 (Local Git Initialization & First Public Push, 2026-12-12):** Passed PII/secret/coordinate audit, verified `inputs/` is ignored (`.gitignore:22`), initialized local Git repository on `main` with local GitHub noreply identity, created atomic Conventional Commits, added `origin` (`https://github.com/juanmasvc-source/biogrid.git`), and completed the first public `git push -u origin main`.
- **MVP — `ADR-0001` Accepted & Follow-Up Docs (2026-12-12):** Accepted `docs/decisions/ADR-0001-mvp-technology-stack.md` (React + Vite + TypeScript PWA + Supabase; server-authoritative `expires_at` timer + scheduled job + idempotent client fallback; VAPID private key and proximity-privacy safeguards); updated `AGENTS.md`, `docs/ARCHITECTURE.md`, `.env.example`, `SECURITY.md`, `CONTRIBUTING.md`, and `docs/AI-USE.md`; pushed to `origin/main`.
- **MVP — Region Correction & Minimal PWA Skeleton (2026-12-13):** Updated Supabase region in `ADR-0001`, `AGENTS.md`, `docs/ARCHITECTURE.md`, and `GAP-021` to `us-west-2` (Oregon, USA — cross-border storage covered by `GAP-021` informed consent and to be reviewed before Pilot); scaffolded `app/` (React + Vite + TypeScript, `vite-plugin-pwa`, `@supabase/supabase-js`, `react-router`, `app/.env.example`, single connection-status page); documented `npm --prefix app` commands in `AGENTS.md`; verified `typecheck`, `lint`, and `build`; pushed to `origin/main`.
- **MVP — Initial Database Schema, RLS & Privacy Docs (2026-12-13):** Drafted and hardened `supabase/migrations/0001`–`0003` (PostGIS in `extensions`, domain enums, core tables without PII beyond `display_name`, partial unique index for one active pickup request per bin, explicit `authenticated`-only table/column grants with zero `anon` access, `SECURITY DEFINER` helpers with empty `search_path`, mandatory RLS blocking client inserts on `bins`/`batches`/`events` and restricting kitchen `pickup_requests` to `p80_90` + `clean_confirmed` inserts and `pending_offer -> cancelled` updates, intentional `security_invoker = false` `recycler_nearby_bins` view, and shift-end/24 h location retention), `supabase/seed.sql` (`FAKE DATA` only, Null Island coordinates), `supabase/tests/rls_checks.sql` (manual RLS verification script), `docs/RLS-matrix.md`, and `docs/decisions/ADR-0002-rbac-and-location-privacy.md` (`Status: Proposed`, noting manual MVP profile creation and disabled open sign-ups in Supabase Auth); moved `GAP-009` to `In progress`.
- **MVP — Supabase Migrations Applied (2026-12-13):** Applied `supabase/migrations/0001`–`0003` without errors in the production Supabase project (`us-west-2`). `supabase/seed.sql` was **not** loaded. Open user sign-up in Supabase Auth is **disabled** (confirmed by the maintainer).
- **MVP — Server-Authoritative Dispatch & Custody Functions (2026-12-13, local only):** Drafted `supabase/migrations/0004_dispatch_functions.sql` (`offer_window`, `max_offers_per_request`, internal `dispatch_next_offer`, event & auto-dispatch triggers, `accept_offer`, `decline_offer`, idempotent `process_expired_offers` with `FOR UPDATE SKIP LOCKED`, `get_my_active_pickup`, `create_batch_from_qr`, `receive_batch`, and revocation of direct client `UPDATE` on `batches`), added `supabase/tests/dispatch_checks.sql`, and updated `docs/RLS-matrix.md` and `ADR-0002` appendix (`Status: Proposed`; `pg_cron` scheduling deferred to `0005`).
- **MVP — ADR-0002 Accepted, 0004 Review Fixes & 0005 Draft (2026-12-13, local commits on `fix/dispatch-0004-review`, not pushed):**
  - `ADR-0002` marked `Accepted` by the maintainer; index and docs updated.
  - Permanent rule added to `AGENTS.md` and `CONTRIBUTING.md`: applied migrations (`0001`–`0003`) are never edited; unapplied `0004` is corrected in place.
  - `0004` fixes: single lock order (request before offer) in all functions, including a request-first `process_expired_offers` with `FOR UPDATE SKIP LOCKED`; `location_max_age()` = 15 min replaces 24 h dispatch freshness; system events store `actor_id = NULL`; cancelling a request expires its pending offers and logs `offer_closed:request_cancelled`; `receive_batch` rejects batches not `in_transit` (`SQLSTATE 55000`); explicit column-level `UPDATE` revoke on `batches`.
  - Offer deadlines in `0004` (`offered_at`, `expires_at`, and all `expires_at` comparisons in `accept_offer`, `decline_offer`, `process_expired_offers`, `dispatch_next_offer`) now use `clock_timestamp()` instead of transaction-start `now()`.
  - `supabase/tests/dispatch_checks.sql`: added checks for double weighing, cancellation closure, and stale (> 15 min) locations.
  - Drafted `supabase/migrations/0005_cron_jobs.sql` (idempotent `pg_cron` jobs: `process_expired_offers` every `10 seconds`, `purge_stale_recycler_locations` hourly), based on Supabase Cron docs (1–59 second schedules on Postgres 15.1.1.61+).
  - Documented the background-PWA location-staleness risk in `ADR-0001` and `docs/ARCHITECTURE.md`; updated `docs/RLS-matrix.md`, `ADR-0002` appendix, and `docs/AI-USE.md` (Claude Code).
- **MVP — SQL Test Runner for `biogrid-dev` (2026-12-14):** Added `supabase/tests/dev_setup.sql` (5 fake users and profiles, refuses to run where BioGrid cron jobs or non-test users exist), `run_all_checks.sql` (isolated, self-rolling-back PASS/FAIL checks) and `README.md` (order of use). Executed in `biogrid-dev` on 2026-12-15: all `PASS` after `0006`.
- **MVP — `0006` RLS Recursion & Role-Guard Fix (drafted 2026-12-14, applied 2026-12-15):** Applied without errors in `biogrid-dev` (all checks `PASS`) and then in production: `supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql` (7 caller-scoped helpers, 9 policies re-created with unchanged semantics, self-check against remaining subqueries, NULL-safe guards in `accept_offer`, `decline_offer`, `get_my_active_pickup`, `create_batch_from_qr`, `receive_batch`); added checks `G01`–`G05` to `run_all_checks.sql`; documented in `docs/RLS-matrix.md` (section 4) and `ADR-0002`.
- **MVP — `0007` Plant-Only Helpers & `0008` Cron History Cleanup (2026-12-15, applied):** Applied both in `biogrid-dev` (all checks `PASS`) and in production, added check `G06`, and corrected the helper description in `docs/RLS-matrix.md` and `ADR-0002`.
- **MVP — App Slice 1: Login, Role Routing & Kitchen Screen (2026-12-15):** Added the typed Supabase client, session and profile context, route guard, kitchen screen, 29 tests, `0009_realtime_publication.sql` (applied 2026-12-22) and `supabase/tests/dev_app_users.sql`. Structure documented in `docs/ARCHITECTURE.md` (section 5).
- **MVP — App Slice 2: Recycler Shift & Offers (2026-12-15):** Added the recycler screen, `0010_recycler_offer_rpcs.sql` (applied 2026-12-22), checks `O01`–`O05`, and tests (58 in total). Documented in `docs/ARCHITECTURE.md` (section 5).
- **MVP — Location Freshness & Server Stamp (2026-12-15):** Drafted `0011`, stopped sending the location time from the app, ended the shift on sign-out, and updated checks `D13`–`D15` and `D17`.
- **MVP — `0009`–`0011` Applied (2026-12-22):** Confirmed by the maintainer: `run_all_checks.sql` gave 60 `PASS` in `biogrid-dev`, the two-browser recycler trial (kitchen + recycler) worked there, and `0009`–`0011` were applied in production. Docs no longer mark them as not applied.
- **MVP — App Slice 3: QR Collection (2026-12-22):** Added the "Recoger con QR" card on the recycler screen (camera through `qr-scanner` after a Spanish explanation, plus a manual field), `collectBatch` calling `create_batch_from_qr`, Spanish messages for a wrong code, a pickup no longer active, and connection or session errors, and a single-request guard against double scans and clicks. 14 new tests (77 in total). No migration needed.
- **MVP — App Slice 4: Plant Screen (2026-12-22):** Replaced the `/planta` placeholder with arriving batches (`in_transit`), a gross/tare form per batch (comma or dot decimals, net weight shown), a confirmation step, `receive_batch` with Spanish messages (already weighed `55000`, invalid values, offline, expired session, no permission), single-request protection, and a "Pesados hoy" list. Moved `singleFlight` to `lib/`. 18 new tests (95 in total). No migration needed.
- **MVP — QR Collection and Plant Screen Tried (2026-12-23):** Confirmed by the maintainer in `biogrid-dev`: collection with the typed QR code and the plant screen work.
- **MVP — Dispatch Hardening (2026-12-23):** One offer per recycler, waiting queue, 2-hour pickup deadline, release, shift-end decline, waiting notice, offer sound and vibration, and client sweeps (`0012`, `0013`, `ADR-0003`, `docs/TEST-MATRIX.md`). It fixed four failures from the maintainer's trials: a hidden second offer, accepted pickups without a deadline, offers left hanging after leaving, and nobody closing offers without cron. Applied in `biogrid-dev` and production; results in "Resume here".
- **MVP — First Deployment & Android Trial (2026-12-28):** Confirmed by the maintainer; results in "Resume here".
- **MVP — Offer Alert Redesign (2026-12-28):** One repeating chime with a long vibration that stops at the tap, on expiry, when the offer disappears, with the shift, on sign-out, and when the screen closes (`recycler/offerAlert.ts`). An "Activar sonido y vibración" button (`recycler/AlertUnlock.tsx`) appears on shift while sound or vibration is blocked. 26 new tests (169 in total). No migration needed.
- **MVP — Android Part 2, Background Location (2026-12-29):** Native foreground service and a report token per shift (`0015`, `ADR-0007` `Accepted`), after a first design that depended on JavaScript failed on a real phone. Results in "Resume here".
- **MVP — Contamination Rejection at Pickup (2027-01-02):** `0017`, `ADR-0010`, 10 new SQL checks and 18 new app tests. Results in "Resume here".
- **MVP — Unattended Pickups (2027-01-02):** `0018`, `ADR-0011`, 10 new SQL checks and 11 new app tests. Results in "Resume here".

---

## In Progress

- Weak signal, on `feat/offline-queue` (see "Resume here"). Next: the rest of production.

---

## Blockers & Open Decisions

1. **Branch protection on GitHub:** Confirm `main` branch protection rules are enabled in repository settings before starting MVP PRs.
2. **Open MVP design & ops items:** offers with the app closed (`GAP-025`, `ADR-0005` part 3), whether recyclers get a release build instead of a debug one (`ADR-0009`), DOM environment for component tests (`@testing-library/react` is installed but needs `jsdom` or similar, not approved yet), notifying the team of unattended pickups (`GAP-002`), photo, plant rejection, and disputes for contamination (`GAP-003`), tests before each deployment (CI), which database and address the production app uses, and map tile provider.

---

## Recent Decisions

- **2027-01-02:** The maintainer decided how weak signal works (`GAP-008`): a queue for level, clean confirmation, and pickup QR codes; a late send never replaces something newer; nothing else is queued; the server decides deadlines by the time of arrival; one queue per user, without coordinates, with a warning on sign-out. Agent choices to confirm (`ADR-0012`, items 7 to 12), mainly: signing out keeps the queue on that device, and asking for a pickup waits for the pending changes of its bin.
- **2027-01-02:** The maintainer accepted `ADR-0011` after trial 20, and asked to merge it. `0018` is applied in `biogrid-dev` and, later that day, in production. The immutability rule now covers `0001`–`0018`.
- **2027-01-02:** The maintainer decided how unattended pickups work (`GAP-002`): a clear message and a button to ask again for the kitchen, a list on the plant screen fed by a function for the plant role only, no automatic retries, and no notifications to the team for now. Agent choices, accepted with `ADR-0011`: a bin marked "Vacío" also leaves the list; attempts are the kitchen's consecutive requests, not the recyclers asked; the time shown is that of the last request; the plant screen also runs the sweep.
- **2027-01-02:** The maintainer accepted `ADR-0010` after trial 19, and asked to merge it. `0017` is applied in `biogrid-dev` and, later that day, in production. The immutability rule now covers `0001`–`0017`.
- **2027-01-02:** The maintainer put contamination rejection at pickup (`GAP-003`) before production: reason from a short list, optional note, no batch, new confirmation by the kitchen; no photo and no plant rejection for now. Agent choices, accepted with `ADR-0010`: four reasons (plastic, glass, metal, other), note of 140 characters, allowed off shift but not after the deadline, the fill level stays, and no other recycler is sent.
- **2027-01-02:** `0016` applied in production by the maintainer, who also found `0015` already applied there. Checks and seed are not run in production. Left for later: `offer-push` and its secrets there, the database of the production app, and a release or debug APK.
- **2027-01-02:** Fixed APK signature (`ADR-0009`, `Accepted` by the maintainer after trial 18): signing after Gradle with `apksigner`; a random password kept next to the key in the backup; another artifact name when the key is missing.
- **2026-12-29:** The maintainer accepted `ADR-0007` after the native design passed on a real phone. The immutability rule now covers `0001`–`0015`.
- **2026-12-29:** The maintainer decided that sending in the background must be fully native, with a report token per shift (`ADR-0007`, `0015`). Agent choices to confirm: at most one stored location every 10 s; the service asks for the token itself, so it never passes through the web code; with no position it still asks whether the shift goes on.
- **2026-12-29:** Background location (`ADR-0007`, `Proposed`, agent choices to confirm): `@capacitor-community/background-geolocation` plus a small native heartbeat; no background sharing without the notification; closing the app stops it; no `ACCESS_BACKGROUND_LOCATION`.
- **2026-12-28:** The maintainer set the shift rules: a password sign-in and signing out leave it off; reopening keeps it only with a location at most 10 minutes old, and says so; the server ends shifts without a location for 10 minutes; accepted pickups stay and pending offers are declined. Design in `ADR-0006`, `Accepted` with its two agent choices (one device per shift; reopening ends a shift that never sent a location). The immutability rule now covers `0001`–`0014`.
- **2026-12-28:** The maintainer chose a native Android app with Capacitor instead of Web Push, in three parts (`ADR-0005`). The maintainer kept the application id `com.gridmakers.biogrid`. Agent choices to confirm: no service worker in the app, Android backup off.
- **2026-12-28:** The offer alert repeats every 3 seconds while the offer is open. Any answer, shift-off, or sign-out tap silences that offer for good, even if the request then fails; the next offer rings normally.
- **2026-12-23:** Maintainer chose Cloudflare Workers static assets, deployed from GitHub, first against `biogrid-dev` (`ADR-0004`). Agent choice to confirm: a new app version waits for the "Actualizar" button instead of reloading by itself.
- **2026-12-23:** Maintainer accepted `ADR-0003`: 2 h to collect, 10 min waiting, recyclers who only declined may be asked again after a release, a warning when 30 minutes are left, and open apps also call the sweep in production. The immutability rule now covers `0001`–`0013`.
- **2026-12-22:** Plant screen: the app checks the form only to help (gross > 0, 0 <= tare <= gross, at most 2 decimals) and asks for confirmation; `receive_batch` decides. A blank tare is sent as `NULL` (no tare recorded, `GAP-010`). Live updates use Realtime on `pickup_requests` plus 15-second polling, because `batches` is not published; no migration was added. The kitchen's organization name is not shown to the plant, because RLS does not allow it.
- **2026-12-22:** QR collection: the app never judges the code; it sends the text as read to `create_batch_from_qr` and only re-reads the accepted pickups to word the server's `P0002` answer. `qr-scanner` (approved by the maintainer) is loaded on demand, and the camera is off unless the recycler is scanning. No offline queue for scans yet.
- **2026-12-22:** `0009`–`0011` applied in `biogrid-dev` (60 checks `PASS`) and then in production. The immutability rule now covers `0001`–`0011`.
- **2026-12-15:** Location freshness for dispatch drops from 15 to 3 minutes, location time is set only by the server (`0011`), and signing out ends the shift first.
- **2026-12-15:** Before acceptance a recycler sees only distance, zone, and deadline. Countdowns use the server clock for display, and the server decides. The bin location opens in Google Maps through a plain link, without keys or embedded maps.
- **2026-12-15:** `0007` and `0008` applied in both projects; the database is closed for now and work moves to the app. In the kitchen screen, changing the fill level clears the clean confirmation, and both are locked while a request is active.
- **2026-12-15:** `0006` applied in `biogrid-dev` (all checks `PASS`) and production. Helpers callable by clients must check the caller themselves, not rely on the policy that uses them (`0007`). `pg_cron` history is kept for 7 days (`0008`).
- **2026-12-14:** RLS policies must not query other RLS-protected tables directly; cross-table checks use caller-scoped `SECURITY DEFINER` boolean helpers (`0006`). Role guards in RPCs use `IS DISTINCT FROM` so a user without a profile is rejected.
- **2026-12-14:** SQL checks run in a separate `biogrid-dev` project (`0001`–`0004` only) with fake users; every check rolls itself back. Fixes to applied migrations go in `0006`.
- **2026-12-14:** Migrations `0004` and `0005` applied in Supabase without errors (Postgres 17.12; 2 `pg_cron` jobs). The immutability rule now covers `0001`–`0005`.
- **2026-12-13:** Offer deadlines in `0004` switched from `now()` (transaction start) to `clock_timestamp()` (real time).
- **2026-12-13:** Maintainer accepted `ADR-0002`; adopted permanent rule that applied migrations (`0001`–`0003`) are never edited; corrected unapplied `0004` in place (lock order, 15-min location freshness, NULL system actor, cancellation closes offers, single weighing) and drafted `0005` (`pg_cron`, not applied).
- **2026-12-13:** Drafted `supabase/migrations/0004_dispatch_functions.sql` and `supabase/tests/dispatch_checks.sql` (server-authoritative dispatch, triggers for `events`, QR pickup RPC, plant `receive_batch` RPC with direct `batches` `UPDATE` revoked); updated `docs/RLS-matrix.md` and `ADR-0002` (`Proposed`); confirmed open sign-up is disabled in Supabase Auth.
- **2026-12-13:** Applied migrations `0001`–`0003` without errors in the Supabase project (`seed.sql` not loaded; open user sign-up disabled in Supabase Auth confirmed by the maintainer; `ADR-0002` remains `Proposed`).
- **2026-12-13:** Hardened `0001`–`0002` in place (column-level `UPDATE` grants on `bins`, `pickup_requests`, `batches`; column-level `INSERT (bin_id, created_by)` on `pickup_requests`; removed client `INSERT` on `bins`, `batches`, `events`; enforced one active request per bin and `p80_90` + `clean_confirmed` on kitchen request insert; documented intentional `security_invoker = false` on `recycler_nearby_bins` and disabled open sign-up in Supabase Auth) and added `supabase/tests/rls_checks.sql` (including positive controls).
- **2026-12-13:** Drafted `ADR-0002` (`Proposed`), `docs/RLS-matrix.md`, and `supabase/migrations/0001`–`0003` + fake `supabase/seed.sql` (explicit `authenticated`-only grants, zero `anon`, mandatory RLS, privacy-preserving `recycler_nearby_bins` view, 24 h / off-shift location cleanup); moved `GAP-009` to `In progress`.
- **2026-12-13:** Corrected Supabase hosting region in `ADR-0001`, `AGENTS.md`, `docs/ARCHITECTURE.md`, and `GAP-021` from São Paulo to `us-west-2` (Oregon, USA), recording cross-border storage under `GAP-021` informed consent (to review before Pilot); scaffolded minimal PWA in `app/` with connection check only.
- **2026-12-12:** Accepted `ADR-0001` (MVP Technology Stack) with server-authoritative `expires_at` timers, VAPID private-key security, and proximity-privacy safeguards; completed follow-up updates to `AGENTS.md`, `docs/ARCHITECTURE.md`, `.env.example`, `SECURITY.md`, `CONTRIBUTING.md`, and `docs/AI-USE.md`.
- **2026-12-12:** Replaced remaining internal `Phase 0` / `Phase 1+` wording in `README.md`, `AGENTS.md`, and `.gitignore` with `Foundation` / `MVP`.
- **2026-12-12:** Configured `origin` remote (`https://github.com/juanmasvc-source/biogrid.git`) and completed first public push to `main` with explicit maintainer confirmation.
- **2026-12-12:** Team confirmed **Apache License 2.0** and publishing `biogrid` as a **public** repository.
- **2026-12-12:** Recorded December 2026 GSC organizer communication allowing teams to continue prototype work before Phase 1 results are released (explicitly not equivalent to advancing to Phase 2; official results remain pending).
- **2026-12-12:** Approved `ADR-0000` (Record Architecture Decisions) by the maintainer.
- **2026-12-12:** Reserved `Phase 1/2/3` strictly for GSC competition stages; standardized internal phases as `Foundation (Dec 2026)`, `MVP (Dec 2026–Jan 2027)`, `Field test (Jan–Feb 2027)`, `Pilot (2027)`, and `Scale (2027–28+)`.
- **2026-12-12:** Aligned Ecuadorian institutional references across docs (`ARCH` for fuels/hydrocarbons, `ARCONEL` for electricity, `Ministerio de Ambiente y Energía (formerly MAATE)`).
- **2026-12-11:** Adopted repository name `biogrid`, selected Apache License 2.0, gitignored `inputs/`, copied logo to `docs/assets/logo.jpg`, and enforced zero-PII public repo rules.

---

## Next Steps

1. **MVP:** contamination rejection, then the rest of production (see "Resume here").
