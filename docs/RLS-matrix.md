# RLS-matrix.md — BioGrid Access Control, Privacy & RPC Matrix

This document summarizes the PostgreSQL privileges (`GRANT`), Row Level Security (`RLS`) policies, and server-authoritative `SECURITY DEFINER` RPCs defined in:

- [supabase/migrations/0001_extensions_enums_tables.sql](../supabase/migrations/0001_extensions_enums_tables.sql)
- [supabase/migrations/0002_rls_helpers_grants_policies.sql](../supabase/migrations/0002_rls_helpers_grants_policies.sql)
- [supabase/migrations/0003_location_retention.sql](../supabase/migrations/0003_location_retention.sql)
- [supabase/migrations/0004_dispatch_functions.sql](../supabase/migrations/0004_dispatch_functions.sql) *(applied 2026-12-14)*
- [supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql](../supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql) *(applied 2026-12-15; see section 4)*
- [supabase/migrations/0007_scope_plant_helpers.sql](../supabase/migrations/0007_scope_plant_helpers.sql) *(applied 2026-12-15; see section 4)*
- [supabase/migrations/0010_recycler_offer_rpcs.sql](../supabase/migrations/0010_recycler_offer_rpcs.sql)
- [supabase/migrations/0011_location_freshness_and_server_stamp.sql](../supabase/migrations/0011_location_freshness_and_server_stamp.sql)
- [supabase/migrations/0012_dispatch_waiting_and_deadlines.sql](../supabase/migrations/0012_dispatch_waiting_and_deadlines.sql) *(see section 5)*
- [supabase/migrations/0013_waiting_notice_and_request_privacy.sql](../supabase/migrations/0013_waiting_notice_and_request_privacy.sql) *(see section 5)*
- Verification scripts (manual run only): [supabase/tests/rls_checks.sql](../supabase/tests/rls_checks.sql), [supabase/tests/dispatch_checks.sql](../supabase/tests/dispatch_checks.sql), [supabase/tests/run_all_checks.sql](../supabase/tests/run_all_checks.sql) (see [supabase/tests/README.md](../supabase/tests/README.md))

`0014` is described in section 6, and `0015` (applied in `biogrid-dev` and production), which gives `anon` its only access, in section 7.

Related documents: [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (`Accepted`), [ADR-0002](decisions/ADR-0002-rbac-and-location-privacy.md) (`Accepted`), `GAP-002`, `GAP-005`, `GAP-007`, `GAP-009`, `GAP-010`, `GAP-011`, `GAP-021`, `GAP-024`.

---

## 1. Global Security Baseline

- **RLS enabled on all tables:** Every table in `public` has `ENABLE ROW LEVEL SECURITY` active.
- **No automatic API grants:** Automatic API grants are disabled in the Supabase project. `PUBLIC` and `anon` are explicitly revoked from schema, tables, sequences, views, and functions.
- **Authenticated-only least-privilege grants:** Explicit table and column-level `GRANT`s are given to `authenticated` only; row visibility and mutations are enforced by RLS policies or hardened `SECURITY DEFINER` RPCs (`SET search_path = ''`).
- **Manual account provisioning (MVP):** Open self-registration is **disabled in Supabase Auth** (confirmed). In the MVP, the maintainer creates user accounts and `public.profiles` rows manually (via SQL or `service_role`).
- **Zero PII beyond `display_name`:** Public tables store no emails, phone numbers, ID numbers, or personal home addresses.
- **Feature-flagged role (`distributor`):** Intentionally has **zero RLS policies** and **zero RPC permissions** (default-deny) until Stage 8 regulatory authorization is resolved (`GAP-005`, `GAP-015`).
- **Authoritative server timestamps & writes (`0004`):**
  - Every timestamp (`offered_at`, `expires_at`, `accepted_at`, `picked_up_at`, `arrived_at`, `events.at`) comes from the server — never from client arguments. Offer deadlines (`offered_at`, `expires_at`, and every comparison against `expires_at`) use `clock_timestamp()` (real time), because `now()` is frozen at transaction start; other timestamps use `now()`.
  - `bins` provisioning: maintainer via SQL or `service_role` only (`GAP-011`).
  - `pickup_offers` & dispatch transitions: mutated exclusively by server triggers and `accept_offer`, `decline_offer`, `process_expired_offers`, and internal `dispatch_next_offer`.
  - `batches`: direct client `INSERT` and `UPDATE` are **revoked** (`0002` + `0004`); batches are created only via `create_batch_from_qr` (`recycler`) and weighed/received only via `receive_batch` (`plant`) so `picked_up_at` and `arrived_at` cannot be forged.
  - `events`: written solely by server functions and triggers (`0004`).
- **Intentional `security_invoker = false` view:** `public.recycler_nearby_bins` uses `security_invoker = false` **on purpose** (Supabase Security Advisor flags this as a `"security definer view"`). It is explicitly gated on `auth.uid()`, `public.current_user_role() = 'recycler'`, and `public.is_user_on_shift() = true`, allowing recyclers to browse nearby bin fill levels without direct `SELECT` on `public.bins` or `public.organizations`.

---

## 2. Direct Table & View Access Matrix by Role (Post-`0004`)

Legend: `R` = `SELECT`, `C` = `INSERT`, `C*` / `U*` = column-restricted `INSERT` / `UPDATE`, `D` = `DELETE`, `—` = Denied (no grant or no RLS policy; use RPC where applicable).

| Object | `anon` | `kitchen` | `recycler` | `plant` | `distributor` *(GAP-005)* | `admin` | Scope & Privacy Rules |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| `organizations` | — | `R` (own org) | — *(via view / RPC)* | `R` (own org) | — | `R` (all) | Read-only for `authenticated`. Kitchen and plant see only their own organization (`org_id`). From `0018` the plant also gets the **names** of kitchens with an unattended pickup, through an RPC (section 10). |
| `profiles` | — | `R, U*` (self) | `R, U*` (self) | `R, U*` (self) | — | `R` (all), `U*` (self) | Created manually by maintainer (open sign-up disabled). `U*` restricted to `(display_name, on_shift, updated_at)`. |
| `bins` | — | `R, U*` (own org) | — *(use view / RPC)* | `R` (bins with batches) | — | `R` (all) | No client `INSERT` (`GAP-011`). `U*` restricted to `(fill_level, clean_confirmed, updated_at)`. Recycler has **no direct table access** (uses `recycler_nearby_bins` before acceptance and `get_my_active_pickup()` after acceptance). |
| `recycler_nearby_bins` *(view)* | — | — | `R` (on-shift, ≤5 km) | — | — | — | Intentionally `security_invoker = false`, gated by `auth.uid()`, role, and `on_shift`. Exposes rounded `approx_distance_m` (100 m steps) and `zone_label` only; hides exact coordinates, `qr_code`, and other recyclers (`GAP-021`). |
| `pickup_requests` | — | `R, C*, U*` (own org's bins) | `R` (offered or accepted by self) | `R` (requests with batches) | — | `R` (all) | Partial unique index allows **at most one active request** (`pending_offer` or `accepted`) per bin. `C*` restricted to `(bin_id, created_by)` when bin is `p80_90` + `clean_confirmed = true`; `AFTER INSERT` trigger auto-calls `dispatch_next_offer`. `U*` restricted to `(status, updated_at)` for `pending_offer -> cancelled`. |
| `pickup_offers` | — | `R` (own org, `accepted` only) | `R` (own offers only) | — | — | `R` (all) | Partial unique index allows **at most one `'offered'` row per request**. Direct table access is read-only; mutations run via `accept_offer`, `decline_offer`, and `process_expired_offers`. |
| `batches` | — | `R` (own org's bins) | `R` (own accepted requests) | `R` (all batches) | — | `R` (all) | **Read-only on direct table access** (column `UPDATE` from `0002`, any `INSERT`/`UPDATE`/`DELETE`, and `batches_plant_update` revoked in `0004`). Created exclusively via `create_batch_from_qr` (`recycler`) and updated exclusively via `receive_batch` (`plant`). |
| `recycler_locations` | — | — | `R, C, U, D` (self only; `C/U` only while `on_shift = true`) | — | — | `R` (all) | **Strict location privacy (`GAP-021`):** No recycler sees another recycler's coordinates; kitchen has **zero access**. Auto-deleted on shift end and purged after 24 h. From `0011` the server sets `updated_at` on every write and ignores the client value. |
| `events` | — | `R` (own actor) | `R` (own actor) | `R` (own actor) | — | `R` (all) | **Read-only for clients.** Populated exclusively by server functions and triggers using `now()` (`GAP-024`). `actor_id` is `NULL` for system-originated events (offer creation, expiry, escalation exhaustion, cancellation closure). |

---

## 3. Security-Definer Functions & `GRANT EXECUTE` Matrix (`0002`–`0004`, `0010`; guards updated by `0006`)

Every function below is defined with `SECURITY DEFINER` (except `server_time()` and `trg_fn_recycler_locations_stamp()`, which read no tables), `SET search_path = ''`, and `REVOKE ALL FROM PUBLIC, anon`.

| Function Signature | `GRANT EXECUTE` | Enforced Caller Role Check | Purpose |
| --- | --- | --- | --- |
| `public.current_user_role()` | `authenticated` | Any authenticated user | Returns `public.profiles.role` for `auth.uid()`. |
| `public.current_user_org_id()` | `authenticated` | Any authenticated user | Returns `public.profiles.org_id` for `auth.uid()`. |
| `public.is_user_on_shift()` | `authenticated` | Any authenticated user | Returns `COALESCE(public.profiles.on_shift, false)` for `auth.uid()`. `0014` narrows it (section 6). |
| `public.cleanup_location_on_shift_end()` | None (trigger only) | Fired by `profiles` trigger | Deletes `recycler_locations` row when `on_shift` becomes `false`. |
| `public.trg_fn_recycler_locations_stamp()` *(`0011`)* | None (trigger only) | Fired `BEFORE INSERT OR UPDATE` on `recycler_locations` | Sets `updated_at = now()`, replacing any client value. |
| `public.purge_stale_recycler_locations()` | None (`service_role` / `postgres`) | Server maintenance / `pg_cron` | Deletes `recycler_locations` for off-shift users or older than 24 h (`0003`; scheduled hourly by `0005`). |
| `public.offer_window()` | `authenticated`, `service_role` | Read-only constant | Returns acceptance timer duration (`interval '30 seconds'`; `interval '60 seconds'` from `0016`). |
| `public.max_offers_per_request()` | `authenticated`, `service_role` | Read-only constant | Returns max sequential offers per request (`5`). |
| `public.location_max_age()` | `authenticated`, `service_role` | Read-only constant | Returns maximum recycler location age for dispatch eligibility (`interval '15 minutes'`; `interval '3 minutes'` from `0011`). |
| `public.dispatch_next_offer(p_request_id uuid)` | `service_role` *(internal)* | Internal / server only | Locks request (then any pending offer), selects nearest on-shift recycler within 5 km with location `updated_at >= now() - location_max_age()` not yet offered, creates `offered` row (`offered_at = clock_timestamp()`, `expires_at = clock_timestamp() + offer_window()`; `offer_created` event with `actor_id = NULL`), or marks request `expired`. |
| `public.trg_fn_bins_fill_level_event()` | None (trigger only) | Fired by `bins` trigger | Logs `fill_level_changed:<level>` in `public.events`. |
| `public.trg_fn_pickup_requests_after_insert()` | None (trigger only) | Fired by `pickup_requests` trigger | Logs `request_created` in `public.events` and calls `dispatch_next_offer(NEW.id)`. |
| `public.trg_fn_pickup_requests_status_event()` | None (trigger only) | Fired by `pickup_requests` trigger | Logs `status_changed:<status>` in `public.events` (`actor_id = NULL` for system `expired`, otherwise `auth.uid()`). |
| `public.trg_fn_pickup_requests_close_offers_on_cancel()` | None (trigger only) | Fired when `pickup_requests.status` becomes `cancelled` | Moves the request's `'offered'` offers to terminal `expired` and logs `offer_closed:request_cancelled` (`actor_id = NULL`). |
| `public.trg_fn_pickup_offers_status_event()` | None (trigger only) | Fired by `pickup_offers` trigger | Logs `status_changed:<status>` in `public.events` (`actor_id = NULL` for system `expired`, otherwise `auth.uid()`). |
| `public.trg_fn_batches_status_event()` | None (trigger only) | Fired by `batches` trigger | Logs `status_changed:<status>` in `public.events`. |
| `public.accept_offer(p_offer_id uuid)` | `authenticated` | `role = 'recycler'` *(NULL-safe in `0006`)* & `recycler_id = auth.uid()` | Reads `request_id` without lock, locks request then offer, revalidates offer; validates `expires_at > clock_timestamp()`; marks offer & request `accepted` (`accepted_by`, `accepted_at = now()`); returns `'accepted'`, `'expired'`, or `'already_taken'`. |
| `public.decline_offer(p_offer_id uuid)` | `authenticated` | `role = 'recycler'` *(NULL-safe in `0006`)* & `recycler_id = auth.uid()` | Reads `request_id` without lock, locks request then offer, revalidates offer; marks offer `declined` (or `expired` if past deadline) and escalates via `dispatch_next_offer`. |
| `public.process_expired_offers()` | `authenticated`, `service_role` | Safe idempotent sweep | Locks `pending_offer` requests that have an overdue `'offered'` row with `FOR UPDATE SKIP LOCKED`, then locks and expires that offer and escalates via `dispatch_next_offer`. Scheduled every 10 s by `0005`. |
| `public.get_my_active_pickup()` | `authenticated` | `role = 'recycler'` *(NULL-safe in `0006`)* & `accepted_by = auth.uid()` | Returns `(bin_label, latitude, longitude, organization_name)` ONLY for pickups currently in `status = 'accepted'` by the caller. |
| `public.get_my_pending_offer()` *(`0010`)* | `authenticated` | `role = 'recycler'` (NULL-safe) & `recycler_id = auth.uid()` | Returns at most one unexpired `'offered'` offer: `(offer_id, expires_at, approx_distance_m, zone_label)`. No coordinates, kitchen name, bin label, or `qr_code`. |
| `public.server_time()` *(`0010`)* | `authenticated` | Any authenticated user | Returns `now()` so the app can correct its countdown (display only). |
| `public.create_batch_from_qr(p_qr_code text)` | `authenticated` | `role = 'recycler'` *(NULL-safe in `0006`)* & `accepted_by = auth.uid()` | Validates scanned QR against caller's active `accepted` pickup, creates `in_transit` batch (`picked_up_at = now()`), marks request `collected`, and resets bin to `empty` / `clean_confirmed = false`. |
| `public.receive_batch(p_batch_id uuid, p_weight_kg numeric, p_tare_kg numeric)` | `authenticated` | `role = 'plant'` *(NULL-safe in `0006`)* | Validates `weight_kg > 0` and `0 <= tare_kg <= weight_kg`; rejects with `SQLSTATE 55000` unless the batch is `in_transit` (no double weighing); sets authoritative `arrived_at = now()` and `status = 'weighed'`. Replaces direct table `UPDATE` on `batches`. |

---

## 4. RLS Recursion Fix & Policy Helpers (`0006` and `0007`, applied 2026-12-15)

**Cause.** Nine `0002` policies used `EXISTS` subqueries on other RLS-protected tables. Those subqueries run with the caller's RLS, so the other table's policies run too, and some query back (for example `bins` → `pickup_requests` → `bins`, or `pickup_requests` → `pickup_offers` → `pickup_requests`). Postgres raises `42P17 infinite recursion detected in policy` (observed in `biogrid-dev`).

**Fix.** Each cross-table lookup moves into a `boolean` helper (`STABLE`, `SECURITY DEFINER`, `SET search_path = ''`, `REVOKE ALL FROM PUBLIC, anon`, `GRANT EXECUTE` to `authenticated` only). Helpers run as the table owner, so no policy runs inside them, and they never return rows, ids, or coordinates. Policy names, commands, roles, and semantics are unchanged. A self-check at the end of `0006` fails the migration if any `public` policy still contains a subquery or if a helper would run under RLS.

**Plant helpers (`0007`).** In `0006`, five helpers depend on the caller's identity or organization, but `bin_arriving_for_plant` and `request_has_batch` did not check the caller: any signed-in user who knew an id could call them via RPC and learn whether that bin or request has a batch. `0007` makes both return the real value only to the `plant` role and `false` to every other role or to a user without a profile. The two policies that use them already require the `plant` role, so table access does not change.

| Helper (`boolean`) | True when |
| --- | --- |
| `bin_in_my_org(bin_id)` | The bin belongs to the caller's organization. |
| `bin_ready_for_request(bin_id)` | The bin belongs to the caller's organization, `fill_level = 'p80_90'` and `clean_confirmed = true`. |
| `bin_arriving_for_plant(bin_id)` | The bin has a pickup request with a batch, and (from `0007`) the caller is `plant`. |
| `request_has_offer_for_me(request_id)` | The caller holds an offer for the request. |
| `request_has_batch(request_id)` | The request has a batch, and (from `0007`) the caller is `plant`. |
| `request_in_my_org(request_id)` | The request's bin belongs to the caller's organization. |
| `request_accepted_by_me(request_id)` | The caller accepted the request. |

| Replaced policy | Table / command | New condition (besides the unchanged role check) |
| --- | --- | --- |
| `bins_plant_arriving_select` | `bins` / `SELECT` | `bin_arriving_for_plant(id)` |
| `pickup_requests_kitchen_select` | `pickup_requests` / `SELECT` | `bin_in_my_org(bin_id)` |
| `pickup_requests_kitchen_insert` | `pickup_requests` / `INSERT` | `created_by = auth.uid()`, `status = 'pending_offer'`, `accepted_by IS NULL`, `bin_ready_for_request(bin_id)` |
| `pickup_requests_kitchen_update` | `pickup_requests` / `UPDATE` | `USING`: `status = 'pending_offer'` + `bin_in_my_org(bin_id)`; `WITH CHECK`: `status = 'cancelled'` + `bin_in_my_org(bin_id)` |
| `pickup_requests_recycler_select` | `pickup_requests` / `SELECT` | `accepted_by = auth.uid() OR request_has_offer_for_me(id)` |
| `pickup_requests_plant_select` | `pickup_requests` / `SELECT` | `request_has_batch(id)` |
| `pickup_offers_kitchen_accepted_select` | `pickup_offers` / `SELECT` | `status = 'accepted'` + `request_in_my_org(request_id)` |
| `batches_kitchen_select` | `batches` / `SELECT` | `request_in_my_org(request_id)` |
| `batches_recycler_select` | `batches` / `SELECT` | `request_accepted_by_me(request_id)` |

**NULL-safe role guards.** For a signed-in user without a profile, `current_user_role()` is `NULL` and `NULL <> 'recycler'` is not true, so the `0004` guards of `accept_offer`, `decline_offer`, `get_my_active_pickup`, `create_batch_from_qr`, and `receive_batch` let that user through. `0006` re-creates them with `IS DISTINCT FROM` (bodies otherwise unchanged) and re-applies their grants. Role comparisons in policies and in `recycler_nearby_bins` fail closed on `NULL` and need no change.

---

## 5. Changes in `0012` and `0013` (`ADR-0003`)

Both are applied in `biogrid-dev` (86 checks, all `PASS`) and in production. Where this section differs from sections 2 to 4, this section is the current state.

### Tables

| Object | Change |
| --- | --- |
| `pickup_requests` | New read-only columns `dispatch_round`, `wait_started_at`, `pickup_deadline` (no client `INSERT` or `UPDATE` grant). `CHECK`: an `accepted` request always has a deadline. |
| `pickup_requests` (recycler `SELECT`) | Policy `pickup_requests_recycler_select` is now `accepted_by = auth.uid()` only. Holding an offer no longer gives access: the row revealed the `bin_id` (and through `recycler_nearby_bins` the kitchen name) before acceptance, and later who accepted it. |
| `pickup_offers` | New columns `dispatch_round`, `released_at`. At most one `offered` row per **recycler** (as well as per request). One offer per recycler, request, and round. |

### Functions

All use `SET search_path = ''` and `SECURITY DEFINER`, with `REVOKE ALL FROM PUBLIC, anon`.

| Function | `GRANT EXECUTE` | Caller check | Purpose |
| --- | --- | --- | --- |
| `pickup_window()`, `max_recycler_wait()` | `authenticated`, `service_role` | Constants | 2 hours to collect; 10 minutes of waiting per round. |
| `release_pickup(p_request_id)` | `authenticated` | `recycler` & `accepted_by = auth.uid()` | Gives up an accepted pickup. `not_active` for any other id, without saying why. |
| `get_my_waiting_notice()` | `authenticated` | `recycler` with an unexpired offer | At most one row: rounded distance and zone of the nearest waiting request. No ids, names, coordinates, or QR code. |
| `get_my_active_pickup()` | `authenticated` | Unchanged | Also returns `request_id` and `pickup_deadline`. Returns nothing after the deadline, so the exact location is no longer shared. |
| `accept_offer`, `decline_offer` | `authenticated` | Unchanged | Accepting sets the deadline. Declining also offers the caller the nearest waiting request. |
| `create_batch_from_qr` | `authenticated` | Unchanged; the shift is not required | `55000` after the deadline. |
| `process_expired_offers()` | `authenticated`, `service_role` | Unchanged | Closes overdue offers, pickups, and waits; retries waiting requests. |
| `dispatch_next_offer(uuid)` | `service_role` | Internal | Nearest **free** recycler, else wait, else expire. |
| `eligible_recyclers`, `recycler_is_busy`, `try_offer_to_recycler`, `dispatch_to_recycler`, `reopen_accepted_request` | None | Internal | Building blocks of dispatch. |
| `trg_fn_profiles_decline_offer_off_shift()` | None (trigger) | `profiles.on_shift` becomes `false` | Declines the pending offer and dispatches the request again. |

New events: `waiting_for_recycler`, `pickup_deadline_passed` (no actor), `pickup_released`, and `offer_closed:shift_ended` (the recycler). A request that returns to `pending_offer` is logged without an actor.

## 6. Changes in `0014` (`ADR-0006`; applied in `biogrid-dev`, and in production on 2026-12-29)

| Object | `GRANT EXECUTE` | Caller check | Change |
| --- | --- | --- | --- |
| `profiles.shift_started_at`, `profiles.shift_session_id` | — | Read like the rest of the row (self, admin) | New. Written only by a trigger; clients have no `UPDATE` on them. |
| `is_user_on_shift()` | `authenticated` | Unchanged | Also false for a stale shift and for a session other than the one that turned it on, so `recycler_locations` rejects those writes. |
| `sync_shift(p_reopening)` | `authenticated` | `recycler`, own shift only | Returns `on`, `off`, `closed_stale`, or `other_device`; ends the caller's shift when stale, or on reopening without any location. |
| `shift_timeout()` | `authenticated`, `service_role` | Read-only constant | `interval '10 minutes'`. |
| `current_session_id()`, `shift_is_stale(uuid)`, `close_stale_shift(uuid)`, `close_stale_shifts()` | None | Internal | Building blocks; never wait for locks. |
| `process_expired_offers()` | Unchanged | Unchanged | Ends stale shifts first. |

`offer_closed:shift_ended` has no actor when the server ends the shift during somebody else's sweep.

## 7. Changes in `0015` (`ADR-0007`; applied in `biogrid-dev` on 2026-12-29, and in production, confirmed on 2027-01-02)

The Android app reports the location from native code, with a token instead of a login session.

| Object | Access | Caller check | Change |
| --- | --- | --- | --- |
| Schema `public` | `USAGE` for `anon` | — | New. Until now `anon` had no access at all. PostgREST needs it to call a function. |
| `shift_report_tokens` | No role | RLS on, no policies | New. One row per recycler: SHA-256 of the token, login session, and time of the last report. |
| `issue_report_token()` | `authenticated` | `recycler`; the shift is on, not stale, and belongs to the caller's session, which still exists | Returns a new token and replaces the earlier one, or `NULL`. |
| `report_location(p_token, p_lat, p_lng)` | **`anon` only** | The token | Stores the location of the token's owner. Returns `ok`, `too_soon`, `invalid`, or `ended`; never raises an error, so no log quotes its arguments. Without coordinates it only answers. |
| `shift_session_is_live(uuid, text)`, `min_report_interval()` | None | Internal | The conditions above; 10 seconds. |
| `trg_fn_profiles_revoke_report_token()` | None (trigger) | Before any write to `profiles.on_shift` | Deletes the token. |

`0015` ends with a check that fails the migration if `anon` could call any other function or read any table of `public`. Check `G12` repeats it. **Every new function must still `REVOKE ALL ... FROM PUBLIC, anon`.**

## 8. Changes in `0016` (`ADR-0008`; applied in `biogrid-dev` on 2027-01-01 and in production on 2027-01-02)

Notifications of offers. `anon` gets nothing new.

| Object | Access | Caller check | Change |
| --- | --- | --- | --- |
| `push_devices` | No role, not even `service_role` | RLS on, no policies | New. Firebase installation ID, user, and login session of a phone. Deleted with the session (foreign key to `auth.sessions`). |
| `register_push_device(p_installation_id)` | `authenticated` | `recycler`, own existing session | Links the phone to the caller's session and takes it from any earlier one. Nobody can read it back. |
| `offer_push_targets(p_offer_id)` | `service_role` | Called by the Edge Function | Installation IDs to notify and whole seconds left (0: closed). No user, place, or distance. |
| `forget_push_device(p_installation_id)` | `service_role` | Called by the Edge Function | Deletes a phone that FCM rejected. |
| `trg_fn_pickup_offers_push()` | None (trigger) | New offer, or an offer closed before its deadline | Reads two Vault secrets and queues a `pg_net` request with the offer id. Never raises an error. |
| `offer_window()` | Unchanged | Unchanged | 60 seconds. |

Checks: `N01`–`N07`, `G13`, `G14`.

## 9. Changes in `0017` (`ADR-0010`; applied in `biogrid-dev` and in production on 2027-01-02)

Contamination rejection at pickup. No policy changes, and `anon` gets nothing new.

| Object | Access | Caller check | Change |
| --- | --- | --- | --- |
| `pickup_requests.rejection_reason`, `rejection_note`, `rejected_at` | Read like the rest of the row: the bin's kitchen, the recycler who accepted, admin | — | New. No client `INSERT` or `UPDATE`. `CHECK`: reason and time exist exactly when the request is `rejected_contaminated`; note of 1–140 characters, only then. |
| `reject_pickup(p_request_id, p_reason, p_note)` | `authenticated` | `recycler` & `accepted_by = auth.uid()`, before the deadline | Closes the request without a batch and withdraws the bin's clean confirmation. `rejected` (also when repeated) or `not_active`, without saying why. |
| `bin_ready_for_request(uuid)` | Unchanged | Unchanged | Same rule, but it locks the bin row (`FOR SHARE`), so a request cannot use a confirmation that is being withdrawn. |

Checks: `C01`–`C08`, `G15`, `G16`.

## 10. Changes in `0018` (`ADR-0011`; applied in `biogrid-dev` and in production on 2027-01-02)

Unattended pickups for the plant screen. No table, grant, or policy changes, and `anon` gets nothing new.

| Object | Access | Caller check | Change |
| --- | --- | --- | --- |
| `get_unattended_pickups()` | `authenticated` | `role = 'plant'`; anyone else, `admin` included, gets `42501` | New, read-only. One row per bin whose last request ended without a recycler: request id, kitchen name, bin label, time of the request, attempts. No coordinates, zone, `qr_code`, user ids, phones, or emails. |

The plant still reads 0 rows of these requests, bins, kitchens, and events in the tables.

Checks: `U01`–`U08`, `G17`, `G18`.

## 11. Changes in `0019` (`ADR-0012`, `Proposed`; **not applied anywhere**)

Late and repeated sends. No table grant or policy changes, and `anon` gets nothing new.

| Object | Access | Caller check | Change |
| --- | --- | --- | --- |
| `save_bin_state(p_bin_id, p_fill_level, p_clean_confirmed, p_base_version, p_base_request_id, p_change_id)` | `authenticated` | `role = 'kitchen'` and a bin of its own organization; anyone else gets `42501` | New. Writes only if the bin and its last request are the ones that the caller saw. `saved` with the version (also when repeated), or `request_active`, `collected`, `rejected`, `changed`. |
| `collect_pickup(p_request_id, p_qr_code)` | `authenticated` | `role = 'recycler'` & `accepted_by = auth.uid()` | New. `collected` (also when repeated), `wrong_code`, `overdue`, or `not_active`, the same for an unknown pickup and someone else's. It calls `create_batch_from_qr()`. |
| `bins.last_change_id`, `last_change_at` | Read like the rest of the row | — | New. A random id and a time. No client `INSERT` or `UPDATE`. |

The direct `UPDATE` of `bins` (`0002`) and `create_batch_from_qr()` stay for earlier app versions.

Checks: `F01`–`F06`, `G19`, `G20`.
