# ADR-0002: RBAC Schema, Row Level Security, and Location Privacy

- **Status:** Proposed
- **Date:** 2026-12-13

## Context

Following `ADR-0001` (accepted 2026-12-12, React + Vite + TypeScript PWA on Supabase in `us-west-2` Oregon), the MVP needs a relational Postgres + PostGIS schema and server-enforced authorization before implementing dispatch logic or connecting real field-test users.

This decision addresses four open gaps:

- `GAP-009`: Authentication, role-based access control (RBAC), and organization scoping across `kitchen`, `recycler`, `plant`, `distributor`, and `admin`.
- `GAP-021`: Geolocation privacy and data minimization under Ecuador's LOPDP (shift-only location capture, no exposure of exact recycler coordinates to other roles, minimal retention, and informed consent for `us-west-2` storage outside Ecuador).
- `GAP-005`: Stage 8 clean-gas distributor dispatch must remain disabled/feature-flagged until regulatory authorization is confirmed (`GAP-015`).
- `GAP-024`: End-to-end batch traceability and response-time measurement for the Quito field test.

In addition, automatic API grants are disabled on this Supabase project, so table, view, sequence, and function privileges must be declared explicitly.

## Decision

Define the initial database schema, RBAC model, and location-privacy controls in three numbered migrations (`supabase/migrations/0001`–`0003`):

1. **Minimal PII data model:** Store operational entities (`organizations`, `profiles`, `bins`, `pickup_requests`, `pickup_offers`, `batches`, `recycler_locations`, `events`) with PostGIS installed in the `extensions` schema. Exclude emails, phone numbers, ID numbers, and personal addresses from public tables; `profiles` stores only `display_name`, `role`, `org_id`, and `on_shift`.
2. **Default-deny grants and mandatory RLS:** Revoke all privileges from `PUBLIC` and `anon`. Grant only the minimum required table/view privileges to `authenticated` (with column-restricted `UPDATE (display_name, on_shift, updated_at)` on `profiles` to prevent role or organization self-escalation). Enable RLS on every public table.
3. **Hardened helper functions:** Use `SECURITY DEFINER` SQL helper functions (`current_user_role()`, `current_user_org_id()`, `is_user_on_shift()`) with `SET search_path = ''` so RLS policies evaluate cleanly without recursive lookups or search-path injection.
4. **Role boundaries (documented in [docs/RLS-matrix.md](../RLS-matrix.md)):**
   - `kitchen`: reads and modifies only bins and pickup requests belonging to its organization; reads its own batches and accepted offer status only (never recycler coordinates).
   - `recycler`: reads only offers addressed to `auth.uid()` (`pickup_offers`) and nearby bins through a privacy-preserving view (`public.recycler_nearby_bins`), which returns rounded distance (`100 m` steps) and coarse `zone_label` only — hiding exact bin coordinates, `qr_code`, and other recyclers.
   - `plant`: reads and updates arriving/received batches (`batches`) and views linked requests/bins for reception and weighing.
   - `distributor`: intentionally has **empty RLS policies** (default-deny, feature-flagged per `GAP-005`).
   - `admin`: read-only (`SELECT`) across all tables for audit and oversight.
5. **Ephemeral location & 24 h retention (`GAP-021`):**
   - `recycler_locations` accepts inserts/updates only from `recycler` for `user_id = auth.uid()` while `profiles.on_shift = true`.
   - No recycler can read another recycler's location; kitchens have zero access to `recycler_locations`.
   - A trigger (`trg_profiles_cleanup_location_off_shift`) immediately deletes the recycler's location row when `on_shift` turns `false`.
   - A retention function (`public.purge_stale_recycler_locations()`, executable by `service_role`/`postgres` only) deletes rows for off-shift users or older than 24 hours; it will be scheduled via `pg_cron` in a follow-up step.
6. **Immutable traceability log (`GAP-024`):** `events` is append-only (`SELECT`, `INSERT` only; no `UPDATE`/`DELETE` granted) to record state transitions and response times.

## Alternatives Considered

1. **Relying on Supabase default grants and client-side filtering:** Rejected — insecure in a public-repo PWA where the anon key is public; any authenticated client could query or tamper with other users' data and coordinates.
2. **Allowing recyclers direct `SELECT` on `public.bins` and `public.recycler_locations`:** Rejected — would expose exact site/recycler GPS coordinates and static `qr_code` values (`GAP-011`, `GAP-021`).
3. **Storing continuous GPS breadcrumb history for route analytics:** Rejected for MVP — creates unnecessary personal tracking risk under Ecuador's LOPDP (`GAP-021`); only current on-shift position is stored and purged on shift end / after 24 hours.

## Consequences

- **Positive:** Strong defense-in-depth (explicit grants + mandatory RLS + hardened `SECURITY DEFINER` helpers + privacy view); zero `anon` exposure; prevents self-escalation of roles; minimizes geolocation exposure for base recyclers.
- **Trade-offs / limitations:**
  - `pickup_offers` is read-only to clients until server-side dispatch RPCs (accept, decline, escalate, expire) are implemented in the next step.
  - Because `public.recycler_nearby_bins` hides exact bin coordinates and `qr_code`, the upcoming dispatch accept RPC must return only the destination details needed once a recycler accepts a pickup (and QR scan verification should be hardened server-side).
  - `purge_stale_recycler_locations()` requires scheduling (e.g., `pg_cron`) once migrations are applied to the Supabase project.
- **Follow-up actions:** Review and accept this ADR; apply migrations in a dedicated step; implement server-authoritative dispatch RPCs (`GAP-002`, `GAP-007`); complete LOPDP legal review before Pilot (`GAP-021`).
