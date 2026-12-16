# ADR-0002: RBAC Schema, Row Level Security, and Location Privacy

- **Status:** Accepted (accepted by the maintainer on 2026-12-13)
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
     - `batches`: `SELECT` only on direct table access (`0004` revokes client `UPDATE` and drops `batches_plant_update`); batches are created exclusively via `create_batch_from_qr` (`recycler`) and weighed/received exclusively via `receive_batch` (`plant`) so `picked_up_at` and `arrived_at` cannot be forged.
     - `events`: `SELECT` only — **no client `INSERT`, `UPDATE`, `DELETE`, or sequence grant**; only server-side functions/triggers write events so `at` cannot be forged (`GAP-024`).
3. **Hardened helper functions:** Use `SECURITY DEFINER` SQL helper functions (`current_user_role()`, `current_user_org_id()`, `is_user_on_shift()`) with `SET search_path = ''` so RLS policies evaluate cleanly without recursive lookups or search-path injection.
4. **Role boundaries & intentional `security_invoker = false` view (documented in [docs/RLS-matrix.md](../RLS-matrix.md)):**
   - `kitchen`: reads/updates fill status on its org's bins; creates `pending_offer` requests (only when `p80_90` + `clean_confirmed`) and may cancel `pending_offer` requests; reads its own batches and accepted offer status (never recycler coordinates).
   - `recycler`: reads only offers addressed to `auth.uid()` (`pickup_offers`) and nearby bins exclusively through `public.recycler_nearby_bins`. This view uses `security_invoker = false` **intentionally** (which Supabase Security Advisor flags as a `"security definer view"`), explicitly protected by `auth.uid()`, `public.current_user_role() = 'recycler'`, and `public.is_user_on_shift() = true`. It returns rounded distance (`100 m` steps) and coarse `zone_label` only — hiding exact bin coordinates, `qr_code`, and other recyclers (`GAP-011`, `GAP-021`).
   - `plant`: reads arriving/received batches and updates reception/weights exclusively via `public.receive_batch(...)`; reads linked requests/bins.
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
- **Follow-up actions:** ~~Review and accept this ADR~~ (accepted 2026-12-13); ~~apply migration `0004_dispatch_functions.sql`~~ (applied 2026-12-14); run manual verification queries in [supabase/tests/rls_checks.sql](../../supabase/tests/rls_checks.sql) and [supabase/tests/dispatch_checks.sql](../../supabase/tests/dispatch_checks.sql); ~~configure `pg_cron` jobs in `0005`~~ (applied 2026-12-14); ~~apply `0006` (RLS recursion and role-guard fix)~~ (applied 2026-12-15); apply `0007` (plant-only helpers) and `0008` (cron history cleanup) to `biogrid-dev`, then to production only if every check in `supabase/tests/run_all_checks.sql` passes; complete LOPDP legal review before Pilot (`GAP-021`).

---

## Appendix: Server-Authoritative Dispatch & Custody Functions (`0004_dispatch_functions.sql`)

Migration `0004_dispatch_functions.sql` completes the server-side state machine on top of `0001`–`0003` (all functions `SECURITY DEFINER` with `SET search_path = ''`, fully qualified identifiers, `REVOKE ALL FROM PUBLIC, anon`, and server `now()` timestamps):

- **Configuration & sequential uniqueness:** `offer_window()` (`30 seconds`), `max_offers_per_request()` (`5`), `pickup_requests.accepted_at`, and partial unique index `idx_pickup_offers_one_pending_per_request` (`WHERE status = 'offered'`).
- **Internal dispatcher (`service_role` only):** `dispatch_next_offer(request_id)` locks the request `FOR UPDATE`, finds the nearest on-shift recycler within 5 km (`ST_DWithin`, fresh location `<= location_max_age()` = 15 min) not previously offered, creates an `'offered'` row with rounded 100 m distance and `offered_at = clock_timestamp()`, `expires_at = clock_timestamp() + offer_window()`, or transitions the request to `'expired'` when no candidates remain or `max_offers_per_request()` is reached.
- **Real-time offer deadlines:** offer deadlines and every `expires_at` comparison (`accept_offer`, `decline_offer`, `process_expired_offers`, `dispatch_next_offer`) use `clock_timestamp()` instead of `now()`, which is frozen at transaction start.
- **Lock order & system actor (review fixes, 2026-12-13):** every function locks the `pickup_requests` row before any `pickup_offers` row; system-originated events (`offer_created`, expirations, escalation exhaustion, cancellation closure) store `actor_id = NULL`. Cancelling a request moves its `'offered'` offers to terminal `expired` and logs `offer_closed:request_cancelled`.
- **Event & auto-dispatch triggers (`GAP-024`):** `AFTER INSERT` on `pickup_requests` logs `request_created` and invokes `dispatch_next_offer`; `AFTER UPDATE` triggers log transitions on `bins.fill_level`, `pickup_requests.status`, `pickup_offers.status`, and `batches.status` into `public.events`.
- **Recycler RPCs (`authenticated`, role `recycler` enforced):**
  - `accept_offer(offer_id)` and `decline_offer(offer_id)` read `request_id` without a lock, lock the request, then lock and revalidate the offer, enforce `expires_at > clock_timestamp()`, and return clear state outcomes (`'accepted'`, `'declined'`, `'expired'`, `'already_taken'`).
  - `get_my_active_pickup()` returns `(bin_label, latitude, longitude, organization_name)` **only** for a pickup currently `accepted` by `auth.uid()` (hiding `qr_code` and all unaccepted bins).
  - `create_batch_from_qr(qr_code)` verifies the scanned QR matches the caller's `accepted` pickup, creates an `in_transit` batch, sets the request to `collected`, and resets the bin to `empty` / `clean_confirmed = false`.
- **Idempotent expiry sweep (`authenticated` + `service_role`):** `process_expired_offers()` locks `pending_offer` requests with an overdue offer using `FOR UPDATE SKIP LOCKED`, expires the offer, and escalates via `dispatch_next_offer` (safe as a client fallback; scheduled every 10 s by `0005_cron_jobs.sql`).
- **Plant reception RPC (`authenticated`, role `plant` enforced):** `receive_batch(batch_id, weight_kg, tare_kg)` validates `weight_kg > 0` and `0 <= tare_kg <= weight_kg`, rejects any batch not in `in_transit` (no double weighing), sets `arrived_at = now()` and `status = 'weighed'`, and revokes direct client `UPDATE` on `public.batches`.

## Appendix: RLS Recursion & NULL-Safe Role Guards (`0006_fix_rls_recursion_and_role_guards.sql`, applied 2026-12-15)

- **Cause of the recursion:** nine `0002` policies on `bins`, `pickup_requests`, `pickup_offers`, and `batches` checked other tables with `EXISTS` subqueries. A subquery inside a policy is itself filtered by RLS, so the other table's policies run, and some of them query the first table again (`bins` ↔ `pickup_requests`, `pickup_requests` ↔ `pickup_offers`, `pickup_requests` ↔ `batches`). Postgres detects the cycle while planning and raises `42P17 infinite recursion detected in policy`, so signed-in reads of those tables fail. This was observed in `biogrid-dev`; the same `0002` is applied in production, where no client uses it yet.
- **Fix:** seven `boolean` helpers (`STABLE`, `SECURITY DEFINER`, `SET search_path = ''`, executable by `authenticated` only) perform the cross-table lookups as the table owner, outside RLS. The nine policies are dropped and re-created with the same names, commands, roles, and semantics. The `0002` subqueries only ever matched rows the same caller could already see, so evaluating them without RLS gives the same result. A self-check aborts the migration if any `public` policy still contains a subquery or a helper would run under RLS. Details: [docs/RLS-matrix.md](../RLS-matrix.md) section 4.
- **Cause of the guard gap:** `current_user_role()` returns `NULL` for an authenticated user with no `profiles` row, and `NULL <> 'recycler'` evaluates to `NULL`, which `IF` treats as false. The `0004` guards of `accept_offer`, `decline_offer`, `get_my_active_pickup`, `create_batch_from_qr`, and `receive_batch` therefore did not reject that user (later code usually failed for other reasons, e.g. a foreign key error in `receive_batch`).
- **Fix:** the five functions are re-created with `IS DISTINCT FROM` (bodies otherwise copied from `0004`) and their `REVOKE`/`GRANT` statements are re-applied. Policies and `recycler_nearby_bins` compare roles in a way that denies access on `NULL` and are unchanged.
- **Verification:** `supabase/tests/run_all_checks.sql` checks `G01`–`G05` and `Q08` expect the guard's `42501`. Every check passed in `biogrid-dev` before `0006` was applied in production (2026-12-15).
- **Correction (`0007_scope_plant_helpers.sql`, not applied yet):** the header of `0006` says every helper answers only about the caller. That is true for five of them, but `bin_arriving_for_plant` and `request_has_batch` do not check the caller, so any signed-in user who knows a bin or request id can learn whether it has a batch (a boolean only; no rows or locations). `0007` makes both return `false` unless `current_user_role() = 'plant'`, including for a user without a profile. Check `G06` covers this.

