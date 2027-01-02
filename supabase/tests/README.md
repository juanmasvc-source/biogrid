# SQL tests

> **SOLO PARA biogrid-dev. NUNCA EJECUTAR EN EL PROYECTO biogrid DE PRODUCCIÓN.**

Manual database checks for a separate, throwaway Supabase project (`biogrid-dev`). Never paste project keys into these files, the repository, or a chat; the SQL Editor needs none.

## Order of use

In the **biogrid-dev** SQL Editor, run each file in full, in this order:

1. `supabase/migrations/0001_extensions_enums_tables.sql`
2. `supabase/migrations/0002_rls_helpers_grants_policies.sql`
3. `supabase/migrations/0003_location_retention.sql`
4. `supabase/migrations/0004_dispatch_functions.sql`
5. `supabase/migrations/0006_fix_rls_recursion_and_role_guards.sql`
6. `supabase/migrations/0007_scope_plant_helpers.sql`
7. `supabase/migrations/0008_cron_history_cleanup.sql` — does nothing while `pg_cron` is not installed
8. `supabase/seed.sql`
9. `supabase/tests/dev_setup.sql` — creates 5 fake users and profiles (safe to re-run)
10. `supabase/migrations/0009_realtime_publication.sql` — live updates for the app; the checks do not need it
11. `supabase/migrations/0010_recycler_offer_rpcs.sql` — recycler offer lookup and server clock
12. `supabase/migrations/0011_location_freshness_and_server_stamp.sql` — 3-minute location limit, time set by the server
13. `supabase/migrations/0012_dispatch_waiting_and_deadlines.sql` — one offer per recycler, waiting queue, pickup deadline
14. `supabase/migrations/0013_waiting_notice_and_request_privacy.sql` — waiting notice, narrower recycler access
15. `supabase/migrations/0014_shift_lifecycle.sql` — the server ends stale shifts
16. `supabase/migrations/0015_shift_report_tokens.sql` — location reports with a shift token (Android app)
17. `supabase/migrations/0016_offer_push.sql` — notifications of offers, 60-second offers (needs Vault and `pg_net`; no secret is needed for the checks)
18. `supabase/migrations/0017_contamination_rejection.sql` — contamination rejection at pickup
19. `supabase/migrations/0018_unattended_pickups.sql` — unattended pickups for the plant screen
20. `supabase/migrations/0019_offline_queue.sql` — late and repeated sends from the offline queue
21. `supabase/tests/run_all_checks.sql` — returns one table: `id`, `descripción`, `esperado`, `resultado` (`PASS`/`FAIL`), `mensaje`

If the project is already set up, run only the migrations it is missing and then step 21.

After `0019`, the table has **144 rows** (141 check ids; `R01` reports 4 rows) and **every row must be `PASS`**. `0005` is **not needed**: the checks call `process_expired_offers()` directly. Do not enable `pg_cron` in `biogrid-dev`. `dev_setup.sql` refuses to run when BioGrid cron jobs exist (a sign of production) or when the project has users outside `@example.invalid`.

## Users for the app

`dev_app_users.sql` creates the profiles of three fake users that can log in to the app. First create `kitchen.dev@example.invalid`, `recycler.dev@example.invalid` and `plant.dev@example.invalid` in the **biogrid-dev** dashboard (Authentication, with "Auto Confirm User") with passwords of your choice. Never store those passwords in the repository. A pickup request expires at once when no recycler on shift has a recent location: keep the recycler screen open with `VITE_DEV_FAKE_LOCATION` set (see `app/.env.example`), or run the optional block at the end of the file.

The maintainer also created `kitchen2.dev`, `recycler2.dev` and `recycler3.dev` (`@example.invalid`) and their profiles by hand for trials with several users; `dev_app_users.sql` does not cover them.

There is no cron job here: deadlines run while a kitchen screen with an active request, or a recycler screen, is open.

To free a bin without finishing its pickup, use "No puedo recoger" in the app, or run this in **biogrid-dev**:

```sql
UPDATE public.pickup_requests
SET status = 'cancelled', updated_at = now()
WHERE bin_id = '22222222-2222-4222-8222-222222222201'
  AND status IN ('pending_offer', 'accepted');
```

## Reading the results

- Every row should be `PASS`. For a `FAIL`, `mensaje` holds the SQLSTATE and error, or the values observed.
- Id groups: `P` positive controls, `R` RLS isolation, `D` dispatch and timers, `Q` QR custody and reception, `G` role guards for a signed-in user without a profile and plant-only policy helpers (`G06`), `O` recycler offer lookup and server clock, `W` one offer per recycler and waiting queue, `L` pickup deadline and release, `S` the shift, `T` location reports with a shift token, `N` notifications of offers, `C` contamination rejection at pickup.
- Each check is rolled back, so the script can be run repeatedly. Only session-temporary objects are created; identity sequences still advance.
- If the dashboard warns about a destructive operation or a table without RLS, it refers to the temporary results table.

## Limits

- One SQL session cannot test real concurrency. The "two recyclers" rule is checked sequentially and through the unique index; a true race needs two sessions (`docs/TEST-MATRIX.md`, section 6).
- Elapsed time is simulated by moving `offered_at` and `expires_at` into the past. To age a location, the fixture briefly disables the `0011` stamp trigger inside the check, which is rolled back.
- The `N` checks replace the two Vault secrets of `0016` and queue requests, all rolled back: nothing is sent, and real secrets stay as they were.
- The `T` checks create fake rows in `auth.sessions`, rolled back like everything else.
- The `dev_setup.sql` users have no password and cannot log in. Because they are inserted with minimal columns, the Auth dashboard may not list them correctly. Give any other account in this project an `@example.invalid` address.

## Other files

`rls_checks.sql` and `dispatch_checks.sql` are the earlier block-by-block manual scripts, kept for reference. `run_all_checks.sql` covers their checks. CHECK 7 of `dispatch_checks.sql` is outdated after `0011`.
