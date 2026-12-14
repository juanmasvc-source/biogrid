-- ============================================================================
-- Migration 0005: pg_cron Scheduling for Expired Offers & Location Purge
-- BioGrid MVP (ADR-0001 server-authoritative timers, GAP-021 retention)
--
-- STATUS: Drafted locally. NOT applied. Requires 0004 to be applied first.
--
-- PREREQUISITE (enable pg_cron before applying this file):
--   Supabase docs (https://supabase.com/docs/guides/cron/install) list two
--   alternative ways to enable the extension:
--     a) Dashboard: Integrations -> Cron Postgres Module -> enable pg_cron, or
--     b) SQL: create extension pg_cron with schema pg_catalog;
--   The CREATE EXTENSION IF NOT EXISTS below covers (b). If the SQL path is
--   refused on this project, enable it from the Dashboard first and re-run.
--   WARNING (same source): disabling pg_cron permanently deletes all jobs.
--
-- SUB-MINUTE SCHEDULES:
--   Supabase docs (https://supabase.com/docs/guides/cron/quickstart): "You can
--   use [1-59] seconds (e.g. `30 seconds`) as the cron syntax to schedule
--   sub-minute Jobs", available "as long as you're on Postgres version
--   15.1.1.61 or later". Verify the project's Postgres version before applying.
--
-- IDEMPOTENCY:
--   Each job is unscheduled by name if it already exists, then recreated.
--   (cron.schedule() with an existing name also upserts per the same docs;
--   the explicit unschedule makes re-runs deterministic.)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;

-- ----------------------------------------------------------------------------
-- 1. Unschedule existing BioGrid jobs (if present)
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_jobname text;
BEGIN
  FOREACH v_jobname IN ARRAY ARRAY[
    'biogrid-process-expired-offers',
    'biogrid-purge-stale-recycler-locations'
  ]
  LOOP
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = v_jobname) THEN
      PERFORM cron.unschedule(v_jobname);
    END IF;
  END LOOP;
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Expired-offer sweep every 10 seconds (server-authoritative timer)
--    public.process_expired_offers() is idempotent and uses
--    FOR UPDATE SKIP LOCKED, so overlapping runs are safe.
-- ----------------------------------------------------------------------------
SELECT cron.schedule(
  'biogrid-process-expired-offers',
  '10 seconds',
  $$SELECT public.process_expired_offers();$$
);

-- ----------------------------------------------------------------------------
-- 3. Hourly purge of stale / off-shift recycler locations (GAP-021)
-- ----------------------------------------------------------------------------
SELECT cron.schedule(
  'biogrid-purge-stale-recycler-locations',
  '0 * * * *',
  $$SELECT public.purge_stale_recycler_locations();$$
);

-- Operational note (same quickstart source): cron.job_run_details is not
-- cleaned up automatically; a retention job for it is a follow-up item.
