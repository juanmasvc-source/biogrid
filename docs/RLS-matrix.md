# RLS-matrix.md — BioGrid Access Control & Privacy Matrix

This document summarizes the PostgreSQL privileges (`GRANT`) and Row Level Security (`RLS`) policies defined in:

- [supabase/migrations/0001_extensions_enums_tables.sql](../supabase/migrations/0001_extensions_enums_tables.sql)
- [supabase/migrations/0002_rls_helpers_grants_policies.sql](../supabase/migrations/0002_rls_helpers_grants_policies.sql)
- [supabase/migrations/0003_location_retention.sql](../supabase/migrations/0003_location_retention.sql)

Related documents: [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (`Accepted`), [ADR-0002](decisions/ADR-0002-rbac-and-location-privacy.md) (`Proposed`), `GAP-005`, `GAP-009`, `GAP-021`, `GAP-024`.

---

## 1. Global Security Baseline

- **RLS enabled on all tables:** Every table in `public` has `ENABLE ROW LEVEL SECURITY` active.
- **No automatic API grants:** Automatic API grants are disabled in the Supabase project. `PUBLIC` and `anon` are explicitly revoked from schema, tables, sequences, views, and functions.
- **Authenticated-only grants:** Explicit minimal `GRANT`s are given to `authenticated` only; row visibility and mutations are enforced by RLS policies.
- **Zero PII beyond `display_name`:** Public tables store no emails, phone numbers, ID numbers, or personal home addresses.
- **Feature-flagged role (`distributor`):** Intentionally has **zero RLS policies** (default-deny) until Stage 8 regulatory authorization is resolved (`GAP-005`, `GAP-015`).
- **Server-side dispatch pending:** Offer creation, acceptance, declination, escalation, and timer expiration (`expires_at`) are not directly writable by clients; they will be implemented via server-side RPCs / Edge Functions in the next step.

---

## 2. Table & View Access Matrix by Role

Legend: `R` = `SELECT`, `C` = `INSERT`, `U` = `UPDATE`, `D` = `DELETE`, `—` = Denied (no grant or no RLS policy).

| Object | `anon` | `kitchen` | `recycler` | `plant` | `distributor` *(GAP-005)* | `admin` | Scope & Privacy Rules |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| `organizations` | — | `R` (own org) | — | `R` (own org) | — | `R` (all) | Read-only for `authenticated`. Kitchen and plant see only their own organization (`org_id`). |
| `profiles` | — | `R, U*` (self) | `R, U*` (self) | `R, U*` (self) | — | `R` (all), `U*` (self) | `U*` is column-restricted to `(display_name, on_shift, updated_at)` so users cannot change `role` or `org_id`. |
| `bins` | — | `R, C, U` (own org) | — *(use view)* | `R` (bins with batches) | — | `R` (all) | Kitchen reads/creates/updates only its org's bins. Recycler has **no direct table access** (cannot read raw `location` or `qr_code`). |
| `recycler_nearby_bins` *(view)* | — | — | `R` (on-shift, ≤5 km) | — | — | — | Returns `bin_id`, `organization_name`, `zone_label`, `bin_label`, `fill_level`, `clean_confirmed`, rounded `approx_distance_m` (100 m steps), and `updated_at`. Hides exact coordinates, `qr_code`, and other recyclers (`GAP-021`). |
| `pickup_requests` | — | `R, C, U` (own org's bins) | `R` (offered or accepted by self) | `R` (requests with batches) | — | `R` (all) | Kitchen creates requests only as `pending_offer` with `created_by = auth.uid()` and `accepted_by IS NULL`. |
| `pickup_offers` | — | `R` (own org, `accepted` only) | `R` (own offers only) | — | — | `R` (all) | Read-only via direct table access. Recycler sees only `recycler_id = auth.uid()`. Kitchen sees accepted offer status only (contains `approx_distance_m`, never recycler coordinates). |
| `batches` | — | `R` (own org's bins) | `R, C` (own accepted requests) | `R, U` (all batches) | — | `R` (all) | Recycler may insert a batch only as `in_transit` (null weights/arrival) for an `accepted` request where `accepted_by = auth.uid()`. Plant views and updates arriving/received batches. |
| `recycler_locations` | — | — | `R, C, U, D` (self only; `C/U` only while `on_shift = true`) | — | — | `R` (all) | **Strict location privacy (`GAP-021`):** A recycler never sees another recycler's coordinates. Kitchen has **zero access** (never sees exact recycler position). Auto-deleted on shift end and purged after 24 h. |
| `events` | — | `R` (own actor), `C` (self) | `R` (own actor), `C` (self) | `R` (own actor), `C` (self) | — | `R` (all), `C` (self) | Append-only (`UPDATE` and `DELETE` not granted). Used for traceability and field-test response-time metrics (`GAP-024`). |

---

## 3. Security-Definer Functions

| Function | Executable by | `search_path` | Purpose |
| --- | --- | :---: | --- |
| `public.current_user_role()` | `authenticated` | `''` (empty) | Returns `public.profiles.role` for `auth.uid()` without recursive RLS lookups. |
| `public.current_user_org_id()` | `authenticated` | `''` (empty) | Returns `public.profiles.org_id` for `auth.uid()`. |
| `public.is_user_on_shift()` | `authenticated` | `''` (empty) | Returns `COALESCE(public.profiles.on_shift, false)` for `auth.uid()`. |
| `public.cleanup_location_on_shift_end()` | Trigger only (`postgres`) | `''` (empty) | Deletes `public.recycler_locations` row immediately when `profiles.on_shift` becomes `false`. |
| `public.purge_stale_recycler_locations()` | `service_role` / `postgres` only | `''` (empty) | Deletes `public.recycler_locations` rows for off-shift users or `updated_at < now() - interval '24 hours'` (to be scheduled via `pg_cron`). |
