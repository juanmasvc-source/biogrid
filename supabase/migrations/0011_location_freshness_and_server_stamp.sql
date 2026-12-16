-- ============================================================================
-- Migration 0011: Shorter Location Freshness and Server-Stamped Location Time
-- BioGrid MVP (ADR-0001 risk table; GAP-021)
--
-- STATUS: Drafted. NOT applied. Requires 0004. Apply to biogrid-dev first
-- (after 0009 and 0010), run supabase/tests/run_all_checks.sql, and apply to
-- production only if every check passes.
--
--   A) location_max_age(): 15 minutes -> 3 minutes. The app reports every 60
--      seconds, so a recycler can miss two reports and still receive offers,
--      while one who closed the app stops receiving them within 3 minutes.
--   B) recycler_locations.updated_at is always set by the server. Clients hold
--      INSERT and UPDATE on this table, so until now a wrong or forged device
--      clock could make a location look fresh (or stale).
--
-- The app version that ships with this migration no longer sends updated_at.
-- Without the trigger below, its updates would not refresh that column.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- A. Maximum location age for dispatch
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.location_max_age()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '3 minutes';
$$;

COMMENT ON FUNCTION public.location_max_age() IS
  'Maximum age (3 min) of a recycler location for dispatch eligibility. Older locations are ignored (closed or backgrounded PWAs stop reporting; see ADR-0001).';

REVOKE ALL ON FUNCTION public.location_max_age() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.location_max_age() TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- B. Server-stamped location time
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_fn_recycler_locations_stamp()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.trg_fn_recycler_locations_stamp() IS
  'Sets recycler_locations.updated_at to the server time on every write, replacing any value sent by the client.';

REVOKE ALL ON FUNCTION public.trg_fn_recycler_locations_stamp() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE TRIGGER trg_recycler_locations_stamp
  BEFORE INSERT OR UPDATE ON public.recycler_locations
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_recycler_locations_stamp();
