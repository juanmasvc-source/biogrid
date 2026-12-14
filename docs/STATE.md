# STATE.md — BioGrid Living Handoff State

## Resume here

**Real state (2026-12-14):**
- Production project (`biogrid`): migrations `0001`–`0005` **applied** without errors (Postgres 17.12; `pg_cron` runs `process_expired_offers` every 10 s and `purge_stale_recycler_locations` hourly).
- Test project (`biogrid-dev`): `run_all_checks.sql` hit `42P17 infinite recursion detected in policy` (circular `0002` RLS policies). The same `0002` is in production; no client uses it yet.
- `supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql` is **drafted, not applied**: replaces 9 recursive policies with caller-scoped helpers and makes the role guards of 5 RPCs NULL-safe. `run_all_checks.sql` now has checks `G01`–`G05` for those guards.

**Next steps (in order):**
1. **Apply `0006` in `biogrid-dev` first**, then run `supabase/tests/run_all_checks.sql` there (order in `supabase/tests/README.md`). **Only if every check is `PASS`**, apply `0006` in the production project `biogrid`. If something fails, fix it in `0006` (still unapplied) and repeat in `biogrid-dev`. Keys are never pasted in the chat or the repo.
2. A later migration: periodic cleanup of `cron.job_run_details` (e.g. keep 7 days).
3. First vertical slice of the app: login and role-based routing; kitchen screen (report fill level, create request); recycler screen (offer with Realtime countdown, accept/decline, bin location, QR scan); plant screen (weighing via `receive_batch`).
4. Team-dependent critical-path items in `docs/GAPS.md` (user interviews, lab outreach, regulatory consultation).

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
- Never edit applied migrations (`0001`–`0005`); changes go in a new migration.

---

- **Last updated:** 2026-12-14
- **Current internal engineering phase:** **MVP (Dec 2026–Jan 2027)** — `ADR-0001` accepted (`us-west-2` Oregon); minimal PWA skeleton in `app/` pushed to `origin/main`; migrations `0001`–`0003` applied in Supabase (`2026-12-13`, `seed.sql` not loaded, open sign-up disabled); `0004_dispatch_functions.sql` and `0005_cron_jobs.sql` applied in Supabase without errors (`2026-12-14`, Postgres 17.12, 2 `pg_cron` jobs); `ADR-0002` `Accepted` (2026-12-13).
- **Competition status:** GSC **Phase 1 (IGNITE)** proposal submitted on **24 November 2026**; results expected **mid-December 2026**. In December 2026, GSC organizers communicated that teams may continue working on prototypes before results are released — **this does NOT mean advancing to GSC Phase 2; official results remain pending**. GSC **Phase 2 (BUILD, until 22 Feb 2027)** milestones are conditional on advancing; internal development, user interviews, and lab outreach continue regardless.

---

## Completed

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
- **MVP — SQL Test Runner for `biogrid-dev` (2026-12-14):** Added `supabase/tests/dev_setup.sql` (5 fake users and profiles, refuses to run where BioGrid cron jobs or non-test users exist), `run_all_checks.sql` (isolated, self-rolling-back PASS/FAIL checks) and `README.md` (order of use). Not executed yet.
- **MVP — `0006` RLS Recursion & Role-Guard Fix (2026-12-14, not applied):** Drafted `supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql` (7 caller-scoped helpers, 9 policies re-created with unchanged semantics, self-check against remaining subqueries, NULL-safe guards in `accept_offer`, `decline_offer`, `get_my_active_pickup`, `create_batch_from_qr`, `receive_batch`); added checks `G01`–`G05` to `run_all_checks.sql`; documented in `docs/RLS-matrix.md` (section 4) and `ADR-0002`.

---

## In Progress

- **MVP:** Migrations `0001`–`0005` live in Supabase (open sign-up disabled); `0006` (RLS recursion and role-guard fix) drafted, pending verification in `biogrid-dev` before production.

---

## Blockers & Open Decisions

1. **GSC Phase 1 results (mid-December 2026):** Determines whether we formally advance to GSC Phase 2 (BUILD); internal engineering proceeds either way.
2. **Branch protection on GitHub:** Confirm `main` branch protection rules are enabled in repository settings before starting MVP PRs.
3. **Open MVP design & ops items:** apply `0006` (verify in `biogrid-dev` first), `cron.job_run_details` retention, exhausted-queue operational notification (`GAP-002`), contamination rejection flow (`GAP-003`), frontend hosting/CI/CD, and map tile provider.

---

## Recent Decisions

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

1. **Test project first:** Apply `0006` in `biogrid-dev`, run `supabase/tests/run_all_checks.sql`, and apply `0006` in production only if every check passes.
2. **MVP:** Build the first vertical slice UI in `app/` (Auth login -> Kitchen fill report -> Recycler timed offer & QR scan -> Plant reception).
