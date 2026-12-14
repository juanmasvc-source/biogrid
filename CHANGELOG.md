# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once releases begin.

## [Unreleased]

### Added
- Foundation (Step 1): Initialized repository root and public governance files (`README.md`, `LICENSE` under Apache 2.0, `.gitignore`, `.env.example`, `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`, and `.github/pull_request_template.md`).
- Foundation (Step 1): Added BioGrid logo asset at `docs/assets/logo.jpg`.
- Foundation (Step 2): Added agent context and transparency documentation (`AGENTS.md`, `CLAUDE.md`, `CONTEXT.md`, `docs/STATE.md`, and `docs/AI-USE.md`).
- Foundation (Step 3): Added `docs/GAPS.md` (classified gap audit with severity summary and critical path to 22 Feb 2027), `docs/ARCHITECTURE.md` (domain roles, 8 stages, state lifecycles, stack pending `ADR-0001`), `docs/ROADMAP.md`, `docs/decisions/README.md`, and `docs/decisions/ADR-0000-record-architecture-decisions.md` (Accepted on 2026-12-12).
- Foundation (Step 4): Added event-driven context-freshness rule (`.agents/rules/context-freshness.md`, with `trigger: always_on` frontmatter) and workflows (`.agents/workflows/start-task.md`, `finish-task.md`, `update-context.md`), plus self-contained `Context Freshness (Always Apply)` section in `AGENTS.md`.
- Foundation (Competition note, Dec 2026): Recorded in `docs/STATE.md` that GSC organizers communicated teams may continue prototype work before Phase 1 results are announced (explicitly noting this does not equate to advancing to Phase 2; official results remain pending).
- Foundation (License confirmation, 2026-12-12): Team approved Apache License 2.0 and public repository visibility; removed provisional license-confirmation wording across docs.
- Foundation (Step 5, 2026-12-12): Completed local Git initialization on `main` with local GitHub noreply identity, verified zero PII/secrets and `inputs/` ignore rule, and recorded initial atomic Conventional Commits.
- Foundation (Public push, 2026-12-12): Added `origin` remote (`https://github.com/juanmasvc-source/biogrid.git`) and pushed `main` to GitHub with maintainer confirmation.
- MVP (2026-12-12): Added `docs/decisions/ADR-0001-mvp-technology-stack.md` (`Status: Proposed` -> `Accepted` on 2026-12-12): React + Vite + TypeScript PWA with Supabase (Postgres + PostGIS, Auth with RLS, Realtime, Edge Functions), offline retry queue, server-authoritative `expires_at` timers (`pg_cron` + idempotent client fallback), Web Push VAPID security, and proximity-privacy safeguards; updated `AGENTS.md`, `docs/ARCHITECTURE.md`, `.env.example`, `SECURITY.md`, `CONTRIBUTING.md`, `docs/decisions/README.md`, and `docs/AI-USE.md`.
- MVP (2026-12-13): Scaffolded minimal PWA in `app/` (React + Vite + TypeScript, `vite-plugin-pwa`, `@supabase/supabase-js`, `react-router`, `app/.env.example`, and single `BioGrid — Connection` diagnostic page with zero business logic) and documented `npm --prefix app` commands in `AGENTS.md`.
- MVP (2026-12-13): Added `supabase/tests/rls_checks.sql` (commented manual verification queries with expected results for `anon`, `kitchen`, `recycler`, `distributor`, and immutable `events`).
- MVP (2026-12-13): Added `supabase/migrations/0001`–`0003` (PostGIS in `extensions`, domain enums, minimal-PII tables, explicit `authenticated`-only grants, `SECURITY DEFINER` helpers with empty `search_path`, mandatory RLS policies, privacy-preserving `recycler_nearby_bins` view, and off-shift/24 h location retention), `supabase/seed.sql` (`FAKE DATA` only, Null Island coordinates), `docs/RLS-matrix.md`, and `docs/decisions/ADR-0002-rbac-and-location-privacy.md` (`Status: Proposed`).

### Changed
- Foundation (Step 3 revisions):
  - `docs/GAPS.md`: Aligned Ecuadorian regulatory institutions (`ARCH` fuels/hydrocarbons, `ARCONEL` electricity, `Ministerio de Ambiente y Energía (formerly MAATE)`), standardized internal phase naming (`Foundation`, `MVP`, `Field test`, `Pilot`, `Scale`), added `Done when (Feb 2027)` criteria for 14 `Must Advance` gaps (including partial `GAP-018` quotes and `GAP-026` advisor-reviewed participation notice and safety acknowledgement), linked `GAP-017` to `GAP-001`, and refined `GAP-022` derived wording.
  - `docs/ARCHITECTURE.md`: Added future `Admin/Dispatcher` role note, clarified exhausted-queue fallback limitation, labeled terminal states pending design, and cleaned Mermaid state-diagram syntax.
  - `docs/ROADMAP.md`: Split into Block A (`Internal Phases`, independent of competition) and Block B (`Competition Milestones`, conditional on advancing); aligned regulatory consultation (`GAP-015`), basic field-test QR labels (`GAP-011`), Pilot/Scale timelines, and `ARCERNNR-002/23` verification note (`ARCONEL-014/25`).
  - `docs/AI-USE.md`: Aligned Section 1 strictly to GSC Phase 1 Slide 27 Declarations, updated internal phase labels (`Foundation`, `MVP onward`), logged Gemini usage for logo, flow illustrations and animated clips, and logged Claude for the reference prototype and video script.
  - `CONTEXT.md`: Clarified Ecuadorian regulatory institution roles (`ARCH`, `ARCONEL`, `Ministerio de Ambiente y Energía (formerly MAATE)`) and `ARCONEL-014/25` verification notes without altering cited regulation titles.
  - `docs/STATE.md` and `CHANGELOG.md`: Removed internal `Phase 0/1+` wording in favor of `Foundation` / `MVP` while reserving `Phase 1/2/3` strictly for GSC competition stages.
- Foundation (Naming cleanup, 2026-12-12): Replaced remaining internal `Phase 0` / `Phase 1+` wording in `README.md`, `AGENTS.md`, and `.gitignore` with `Foundation` / `MVP`.
- MVP (2026-12-13): Updated Supabase project region in `ADR-0001`, `AGENTS.md`, `docs/ARCHITECTURE.md`, and `docs/GAPS.md` (`GAP-021`) from São Paulo to `us-west-2` (Oregon, USA), noting cross-border data storage covered by participant informed consent (`GAP-021`) and scheduled for pre-Pilot review.
- MVP (2026-12-13): Restricted `pickup_requests` `INSERT` grant to `(bin_id, created_by)` in `0002`, updated `docs/RLS-matrix.md`, and added positive controls, missing-user warning, and `distributor` self-profile clarification to `supabase/tests/rls_checks.sql`.
- MVP (2026-12-13): Hardened `supabase/migrations/0001`–`0002` in place (partial unique index for one active pickup request per bin; column-restricted `UPDATE` grants on `bins`, `pickup_requests`, `batches`; removed client `INSERT` on `bins`, `batches`, and `events` plus `events_id_seq` grant; required `fill_level = 'p80_90' AND clean_confirmed = true` on kitchen request insert and `pending_offer -> cancelled` on kitchen update) and documented intentional `security_invoker = false` on `recycler_nearby_bins` plus manual MVP profile provisioning (open sign-up disabled) in `docs/RLS-matrix.md` and `ADR-0002`.
- MVP (2026-12-13): Applied `supabase/migrations/0001`–`0003` without errors in the Supabase project (`us-west-2`; `supabase/seed.sql` not loaded; open user sign-up disabled pending maintainer confirmation; `ADR-0002` remains `Proposed`).
- MVP (2026-12-13): Moved `GAP-009` to `In progress` in `docs/GAPS.md` (with updated severity summary totals) and indexed `ADR-0002` (`Proposed`) in `docs/decisions/README.md` and `docs/ARCHITECTURE.md`.
