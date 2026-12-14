# RLS-matrix.md — BioGrid Access Control & Privacy Matrix

This document summarizes the PostgreSQL privileges (`GRANT`) and Row Level Security (`RLS`) policies defined in:

- [supabase/migrations/0001_extensions_enums_tables.sql](../supabase/migrations/0001_extensions_enums_tables.sql)
- [supabase/migrations/0002_rls_helpers_grants_policies.sql](../supabase/migrations/0002_rls_helpers_grants_policies.sql)
- [supabase/migrations/0003_location_retention.sql](../supabase/migrations/0003_location_retention.sql)
- Verification script (manual run after applying migrations): [supabase/tests/rls_checks.sql](../supabase/tests/rls_checks.sql)

Related documents: [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (`Accepted`), [ADR-0002](decisions/ADR-0002-rbac-and-location-privacy.md) (`Proposed`), `GAP-005`, `GAP-009`, `GAP-011`, `GAP-021`, `GAP-024`.

---

## 1. Global Security Baseline

- **RLS enabled on all tables:** Every table in `public` has `ENABLE ROW LEVEL SECURITY` active.
- **No automatic API grants:** Automatic API grants are disabled in the Supabase project. `PUBLIC` and `anon` are explicitly revoked from schema, tables, sequences, views, and functions.
- **Authenticated-only least-privilege grants:** Explicit table and column-level `GRANT`s are given to `authenticated` only; row visibility and mutations are enforced by RLS policies.
- **Manual account provisioning (MVP):** Open self-registration **must be disabled in Supabase Auth**. In the MVP, the maintainer creates user accounts and `public.profiles` rows manually (via SQL or `service_role`).
- **Zero PII beyond `display_name`:** Public tables store no emails, phone numbers, ID numbers, or personal home addresses.
- **Feature-flagged role (`distributor`):** Intentionally has **zero RLS policies** (default-deny) until Stage 8 regulatory authorization is resolved (`GAP-005`, `GAP-015`).
- **Server-side writes for sensitive transitions:**
  - `bins` provisioning: maintainer via SQL or `service_role` only (`GAP-011`).
  - `pickup_offers` & dispatch state transitions (accept, decline, escalate, expire): server-side RPCs / Edge Functions (next step).
  - `batches` creation: server-side function that validates QR codes and sets authoritative timestamps (next step).
  - `events` insertion: server-side functions/triggers only so `at` cannot be forged by clients (`GAP-024`).
- **Intentional `security_invoker = false` view:** `public.recycler_nearby_bins` uses `security_invoker = false` **on purpose** (Supabase Security Advisor flags this as a `"security definer view"`). It is explicitly gated on `auth.uid()`, `public.current_user_role() = 'recycler'`, and `public.is_user_on_shift() = true`, allowing recyclers to browse nearby bin fill levels without granting direct `SELECT` on `public.bins` or `public.organizations`.

---

## 2. Table & View Access Matrix by Role

Legend: `R` = `SELECT`, `C` = `INSERT`, `U*` = column-restricted `UPDATE`, `D` = `DELETE`, `—` = Denied (no grant or no RLS policy).

| Object | `anon` | `kitchen` | `recycler` | `plant` | `distributor` *(GAP-005)* | `admin` | Scope & Privacy Rules |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| `organizations` | — | `R` (own org) | — | `R` (own org) | — | `R` (all) | Read-only for `authenticated`. Kitchen and plant see only their own organization (`org_id`). |
| `profiles` | — | `R, U*` (self) | `R, U*` (self) | `R, U*` (self) | — | `R` (all), `U*` (self) | Created manually by maintainer (open sign-up disabled). `U*` is column-restricted to `(display_name, on_shift, updated_at)` so users cannot change `role` or `org_id`. |
| `bins` | — | `R, U*` (own org) | — *(use view)* | `R` (bins with batches) | — | `R` (all) | No client `INSERT` (maintainer provisions via SQL/`service_role`, `GAP-011`). `U*` restricted to `(fill_level, clean_confirmed, updated_at)`. Recycler has **no direct table access** (cannot read raw `location` or `qr_code`). |
| `recycler_nearby_bins` *(view)* | — | — | `R` (on-shift, ≤5 km) | — | — | — | Intentionally `security_invoker = false`, gated by `auth.uid()`, role, and `on_shift`. Returns `bin_id`, `organization_name`, `zone_label`, `bin_label`, `fill_level`, `clean_confirmed`, rounded `approx_distance_m` (100 m steps), and `updated_at`. Hides exact coordinates, `qr_code`, and other recyclers (`GAP-021`). |
| `pickup_requests` | — | `R, C*, U*` (own org's bins) | `R` (offered or accepted by self) | `R` (requests with batches) | — | `R` (all) | Partial unique index allows **at most one active request** (`pending_offer` or `accepted`) per bin. `C*` is column-restricted to `(bin_id, created_by)` and kitchen `INSERT` requires `status = 'pending_offer'`, `created_by = auth.uid()`, `accepted_by IS NULL`, and target bin `fill_level = 'p80_90' AND clean_confirmed = true`. `U*` restricted to `(status, updated_at)` with `USING (status = 'pending_offer')` and `WITH CHECK (status = 'cancelled')`. |
| `pickup_offers` | — | `R` (own org, `accepted` only) | `R` (own offers only) | — | — | `R` (all) | Read-only via direct table access (mutated by server dispatch RPCs in next step). Recycler sees only `recycler_id = auth.uid()`. Kitchen sees accepted offer status only (`approx_distance_m`, never recycler coordinates). |
| `batches` | — | `R` (own org's bins) | `R` (own accepted requests) | `R, U*` (all batches) | — | `R` (all) | No client `INSERT` (created by server QR-validation function in next step). Plant `U*` restricted to `(arrived_at, weight_kg, tare_kg, status, updated_at)`. |
| `recycler_locations` | — | — | `R, C, U, D` (self only; `C/U` only while `on_shift = true`) | — | — | `R` (all) | **Strict location privacy (`GAP-021`):** A recycler never sees another recycler's coordinates. Kitchen has **zero access** (never sees exact recycler position). Auto-deleted on shift end and purged after 24 h. |
| `events` | — | `R` (own actor) | `R` (own actor) | `R` (own actor) | — | `R` (all) | **Read-only for clients** (no `INSERT`, `UPDATE`, `DELETE`, or sequence grant). Only server-side functions/triggers write events so `at` cannot be forged (`GAP-024`). |

---

## 3. Security-Definer Functions

| Function | Executable by | `search_path` | Purpose |
| --- | --- | :---: | --- |
| `public.current_user_role()` | `authenticated` | `''` (empty) | Returns `public.profiles.role` for `auth.uid()` without recursive RLS lookups. |
| `public.current_user_org_id()` | `authenticated` | `''` (empty) | Returns `public.profiles.org_id` for `auth.uid()`. |
| `public.is_user_on_shift()` | `authenticated` | `''` (empty) | Returns `COALESCE(public.profiles.on_shift, false)` for `auth.uid()`. |
| `public.cleanup_location_on_shift_end()` | Trigger only (`postgres`) | `''` (empty) | Deletes `public.recycler_locations` row immediately when `profiles.on_shift` becomes `false`. |
| `public.purge_stale_recycler_locations()` | `service_role` / `postgres` only | `''` (empty) | Deletes `public.recycler_locations` rows for off-shift users or `updated_at < now() - interval '24 hours'` (to be scheduled via `pg_cron`). |
