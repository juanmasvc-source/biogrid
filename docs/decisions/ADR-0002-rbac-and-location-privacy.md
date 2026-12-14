# ADR-0002: RBAC Schema, Row Level Security, and Location Privacy

- **Status:** Proposed
- **Date:** 2026-12-13

## Context

Following `ADR-0001` (accepted 2026-12-12, React + Vite + TypeScript PWA on Supabase in `us-west-2` Oregon), the MVP needs a relational Postgres + PostGIS schema and server-enforced authorization before implementing dispatch logic or connecting real field-test users.

This decision addresses five open gaps:

- `GAP-009`: Authentication, role-based access control (RBAC), and organization scoping across `kitchen`, `recycler`, `plant`, `distributor`, and `admin`.
- `GAP-021`: Geolocation privacy and data minimization under Ecuador's LOPDP (shift-only location capture, no exposure of exact recycler coordinates to other roles, minimal retention, and informed consent for `us-west-2` storage outside Ecuador).
- `GAP-005`: Stage 8 clean-gas distributor dispatch must remain disabled/feature-flagged until regulatory authorization is confirmed (`GAP-015`).
- `GAP-011`: Bin and QR provisioning must remain under maintainer control to limit tag spoofing.
- `GAP-024`: End-to-end batch traceability and response-time measurement with tamper-resistant timestamps for the Quito field test.

In addition, automatic API grants are disabled on this Supabase project, so table, view, sequence, and function privileges must be declared explicitly.

## Decision

Define the initial database schema, RBAC model, and location-privacy controls in three numbered migrations (`supabase/migrations/0001`–`0003`):

1. **Minimal PII data model & manual MVP onboarding:**
   - Store operational entities (`organizations`, `profiles`, `bins`, `pickup_requests`, `pickup_offers`, `batches`, `recycler_locations`, `events`) with PostGIS in `extensions`. Exclude emails, phone numbers, ID numbers, and personal addresses from public tables; `profiles` stores only `display_name`, `role`, `org_id`, and `on_shift`.
   - **Open user sign-up must be disabled in Supabase Auth.** In the MVP, accounts and `public.profiles` rows are provisioned manually by the maintainer (SQL / `service_role`).
   - Enforce **at most one active pickup request per bin** (`status IN ('pending_offer', 'accepted')`) via a partial unique index (`idx_pickup_requests_one_active_per_bin`).
2. **Default-deny grants, column-level restrictions, and mandatory RLS:**
   - Revoke all privileges from `PUBLIC` and `anon`. Enable RLS on every public table.
   - Grant only least-privilege table and column-level rights to `authenticated`:
     - `profiles`: `SELECT`, `UPDATE (display_name, on_shift, updated_at)` (blocks self-escalation of `role` or `org_id`).
     - `bins`: `SELECT`, `UPDATE (fill_level, clean_confirmed, updated_at)` — **no client `INSERT`** (provisioned by maintainer via SQL / `service_role`, `GAP-011`).
     - `pickup_requests`: `SELECT`, `INSERT`, `UPDATE (status, updated_at)` — kitchen `INSERT` requires the target bin to have `fill_level = 'p80_90' AND clean_confirmed = true`; kitchen `UPDATE` requires `USING (status = 'pending_offer')` and `WITH CHECK (status = 'cancelled')` so kitchens cannot forge `accepted` or `collected`.
     - `pickup_offers`: `SELECT` only (mutated exclusively by upcoming server-side dispatch RPCs).
     - `batches`: `SELECT`, `UPDATE (arrived_at, weight_kg, tare_kg, status, updated_at)` — **no client `INSERT`** (batches will be created by a server-side function validating the QR code and setting authoritative timestamps).
     - `events`: `SELECT` only — **no client `INSERT`, `UPDATE`, `DELETE`, or sequence grant**; only server-side functions/triggers write events so `at` cannot be forged (`GAP-024`).
3. **Hardened helper functions:** Use `SECURITY DEFINER` SQL helper functions (`current_user_role()`, `current_user_org_id()`, `is_user_on_shift()`) with `SET search_path = ''` so RLS policies evaluate cleanly without recursive lookups or search-path injection.
4. **Role boundaries & intentional `security_invoker = false` view (documented in [docs/RLS-matrix.md](../RLS-matrix.md)):**
   - `kitchen`: reads/updates fill status on its org's bins; creates `pending_offer` requests (only when `p80_90` + `clean_confirmed`) and may cancel `pending_offer` requests; reads its own batches and accepted offer status (never recycler coordinates).
   - `recycler`: reads only offers addressed to `auth.uid()` (`pickup_offers`) and nearby bins exclusively through `public.recycler_nearby_bins`. This view uses `security_invoker = false` **intentionally** (which Supabase Security Advisor flags as a `"security definer view"`), explicitly protected by `auth.uid()`, `public.current_user_role() = 'recycler'`, and `public.is_user_on_shift() = true`. It returns rounded distance (`100 m` steps) and coarse `zone_label` only — hiding exact bin coordinates, `qr_code`, and other recyclers (`GAP-011`, `GAP-021`).
   - `plant`: reads and updates arriving/received batches (`arrived_at`, `weight_kg`, `tare_kg`, `status`, `updated_at`) and reads linked requests/bins.
   - `distributor`: intentionally has **empty RLS policies** (default-deny, feature-flagged per `GAP-005`).
   - `admin`: read-only (`SELECT`) across all tables for audit and oversight.
5. **Ephemeral location & 24 h retention (`GAP-021`):**
   - `recycler_locations` accepts inserts/updates only from `recycler` for `user_id = auth.uid()` while `profiles.on_shift = true`.
   - No recycler can read another recycler's location; kitchens have zero access to `recycler_locations`.
   - Trigger `trg_profiles_cleanup_location_off_shift` immediately deletes the recycler's location row when `on_shift` becomes `false`.
   - Retention function `public.purge_stale_recycler_locations()` (executable by `service_role`/`postgres` only) deletes rows for off-shift users or older than 24 hours; to be scheduled via `pg_cron` in a follow-up step.

## Alternatives Considered

1. **Allowing client-side `INSERT` on `bins`, `batches`, and `events`, or table-wide `UPDATE` on `pickup_requests`:** Rejected — lets a compromised client forge pickup timestamps (`events.at`), create unverified batches without QR checks, register rogue bins, or mark requests `collected`.
2. **Using `security_invoker = true` on `public.recycler_nearby_bins`:** Rejected — would require granting `recycler` direct `SELECT` on `public.bins` and `public.organizations`, exposing exact coordinates and `qr_code` columns. Keeping `security_invoker = false` with explicit `auth.uid()`, role, and `on_shift` guards provides stricter data minimization.
3. **Enabling open self-registration in Supabase Auth:** Rejected for MVP — allows arbitrary public sign-ups to a closed 2–3 kitchen field test without vetted role assignment.

## Consequences

- **Positive:** Defense-in-depth across grants, column privileges, RLS, and server-owned timestamps; zero `anon` exposure; prevents role escalation and forged `events.at`; minimizes geolocation exposure for base recyclers.
- **Trade-offs / operational notes:**
  - Supabase Security Advisor will report a warning for `public.recycler_nearby_bins` (`security definer view`); this is expected and documented above.
  - Maintainer must disable open sign-ups in Supabase Auth dashboard and provision test profiles manually.
  - `pickup_offers` mutations, `batches` creation (QR pickup), and `events` logging depend on upcoming server-side RPCs/triggers in the next step.
- **Follow-up actions:** Review and accept this ADR; apply migrations in a dedicated step; run manual verification queries in [supabase/tests/rls_checks.sql](../../supabase/tests/rls_checks.sql); implement server-authoritative dispatch & QR pickup RPCs (`GAP-002`, `GAP-007`); complete LOPDP legal review before Pilot (`GAP-021`).
