-- ============================================================================
-- Migration 0009: Publish bins and pickup_requests to Supabase Realtime
-- BioGrid MVP (ADR-0001 live state sync)
--
-- STATUS: Drafted. NOT applied. Apply to biogrid-dev first, then to production.
--
-- The app subscribes to changes in these two tables to refresh the kitchen
-- screen. Idempotent: a table already in the publication is skipped.
--
-- Privacy: Realtime evaluates the SELECT policies of each subscriber before
-- sending INSERT and UPDATE rows, so a kitchen only receives its own bins and
-- requests. DELETE events are not filtered by RLS and carry only the primary
-- key; clients cannot delete rows in either table.
-- ============================================================================

DO $migration$
DECLARE
  v_table text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime'
  ) THEN
    RAISE EXCEPTION '0009: publication supabase_realtime does not exist; enable Realtime in this project first.';
  END IF;

  FOREACH v_table IN ARRAY ARRAY['bins', 'pickup_requests'] LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = v_table
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', v_table);
    END IF;
  END LOOP;
END;
$migration$;
