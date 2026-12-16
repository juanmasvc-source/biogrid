-- ============================================================================
-- Migration 0008: Daily Cleanup of pg_cron Run History
-- BioGrid MVP (follow-up to 0005)
--
-- STATUS: Drafted. NOT applied. Apply to biogrid-dev first, then to production.
--
-- pg_cron records every run in cron.job_run_details and never deletes old
-- rows. The 10-second job from 0005 alone adds up to 8,640 rows per day.
--
-- If pg_cron is NOT installed (biogrid-dev), this migration does nothing. If
-- it is, a daily job deletes rows older than 7 days. Re-running is safe: an
-- existing job with the same name is unscheduled first.
--
-- Age is measured by end_time, or by start_time for runs that never recorded
-- an end.
-- ============================================================================

DO $migration$
DECLARE
  c_jobname constant text := 'biogrid-cleanup-cron-history';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
    RAISE NOTICE '0008: pg_cron is not installed; nothing to schedule.';
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = c_jobname) THEN
    PERFORM cron.unschedule(c_jobname);
  END IF;

  -- Daily at 08:30 in the pg_cron time zone (GMT by default).
  PERFORM cron.schedule(
    c_jobname,
    '30 8 * * *',
    $job$DELETE FROM cron.job_run_details WHERE COALESCE(end_time, start_time) < now() - interval '7 days';$job$
  );
END;
$migration$;
