-- ============================================================================
-- Migration 0003: Recycler Location Retention & Shift-End Cleanup (GAP-021)
-- BioGrid MVP
--
-- Enforces location data minimization:
--   1. Trigger immediately deletes a user's row in public.recycler_locations
--      whenever profiles.on_shift becomes false.
--   2. Retention function public.purge_stale_recycler_locations() removes any
--      location row belonging to an off-shift user or older than 24 hours.
--   3. Scheduled execution (pg_cron) is documented below and will be enabled
--      in a later operational setup step.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Trigger: Immediate Cleanup When Recycler Goes Off-Shift
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cleanup_location_on_shift_end()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.on_shift = false THEN
    DELETE FROM public.recycler_locations
    WHERE user_id = NEW.id;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.cleanup_location_on_shift_end() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER trg_profiles_cleanup_location_off_shift
  AFTER UPDATE OF on_shift ON public.profiles
  FOR EACH ROW
  WHEN (OLD.on_shift IS DISTINCT FROM NEW.on_shift AND NEW.on_shift = false)
  EXECUTE FUNCTION public.cleanup_location_on_shift_end();

-- ----------------------------------------------------------------------------
-- 2. Retention Purge Function (Off-Shift or Older Than 24 Hours)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_stale_recycler_locations()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_deleted integer;
BEGIN
  DELETE FROM public.recycler_locations AS rl
  WHERE rl.updated_at < now() - interval '24 hours'
     OR NOT EXISTS (
       SELECT 1
       FROM public.profiles AS p
       WHERE p.id = rl.user_id
         AND p.on_shift = true
     );

  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted;
END;
$$;

COMMENT ON FUNCTION public.purge_stale_recycler_locations() IS
  'Deletes recycler_locations rows for users who are off-shift or whose coordinates are older than 24 hours (GAP-021).';

-- Restrict execution to server/admin maintenance roles only (service_role / postgres).
REVOKE ALL ON FUNCTION public.purge_stale_recycler_locations() FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 3. Future Scheduling Note (To Be Enabled Later)
-- ----------------------------------------------------------------------------
-- Once pg_cron is verified and enabled on the Supabase project, schedule hourly
-- cleanup of stale recycler locations (do not run during initial schema setup):
--
--   SELECT cron.schedule(
--     'purge-stale-recycler-locations',
--     '0 * * * *',
--     $$SELECT public.purge_stale_recycler_locations();$$
--   );
