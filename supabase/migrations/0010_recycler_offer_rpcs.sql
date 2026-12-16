-- ============================================================================
-- Migration 0010: Recycler Offer Lookup, Server Clock, and Offer Realtime
-- BioGrid MVP (ADR-0001 server-authoritative timers; GAP-009, GAP-021)
--
-- STATUS: Drafted. NOT applied. Requires 0004 and 0006. Apply to biogrid-dev
-- first, run supabase/tests/run_all_checks.sql, and apply to production only
-- if every check passes.
--
--   A) server_time(): lets the app correct its countdown for a wrong device
--      clock. Display only: accept_offer and decline_offer still decide with
--      the server clock.
--   B) get_my_pending_offer(): the caller's current offer with only what is
--      needed to decide (deadline, rounded distance, coarse zone). It never
--      returns coordinates, the kitchen name, the bin label, or the QR code;
--      those stay hidden until acceptance (GAP-021).
--   C) Adds pickup_offers to the supabase_realtime publication. Realtime
--      applies the SELECT policies of each subscriber, so a recycler only
--      receives offers addressed to them.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- A. Server clock
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.server_time()
RETURNS timestamptz
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT now();
$$;

COMMENT ON FUNCTION public.server_time() IS
  'Current server time, used by the app to correct countdowns for device clock error (display only).';

REVOKE ALL ON FUNCTION public.server_time() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.server_time() TO authenticated;

-- ----------------------------------------------------------------------------
-- B. Current offer of the calling recycler (at most one row)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_pending_offer()
RETURNS TABLE (
  offer_id          uuid,
  expires_at        timestamptz,
  approx_distance_m integer,
  zone_label        text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  -- A recycler can hold offers for several requests; the one that expires
  -- first is returned, and the next one after it is answered or expires.
  RETURN QUERY
  SELECT
    o.id,
    o.expires_at,
    o.approx_distance_m,
    org.zone_label
  FROM public.pickup_offers AS o
  JOIN public.pickup_requests AS r
    ON r.id = o.request_id
  JOIN public.bins AS b
    ON b.id = r.bin_id
  JOIN public.organizations AS org
    ON org.id = b.org_id
  WHERE o.recycler_id = auth.uid()
    AND o.status = 'offered'
    AND o.expires_at > clock_timestamp()
    AND r.status = 'pending_offer'
  ORDER BY o.expires_at, o.id
  LIMIT 1;
END;
$$;

COMMENT ON FUNCTION public.get_my_pending_offer() IS
  'Returns the calling recycler''s unexpired offer (at most one row) with deadline, rounded distance, and coarse zone only; no coordinates, kitchen name, bin label, or qr_code.';

REVOKE ALL ON FUNCTION public.get_my_pending_offer() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_pending_offer() TO authenticated;

-- ----------------------------------------------------------------------------
-- C. Realtime publication (idempotent)
-- ----------------------------------------------------------------------------
DO $migration$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime'
  ) THEN
    RAISE EXCEPTION '0010: publication supabase_realtime does not exist; enable Realtime in this project first.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'pickup_offers'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.pickup_offers;
  END IF;
END;
$migration$;
