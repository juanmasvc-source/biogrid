-- ============================================================================
-- Migration 0013: Waiting-Request Notice and Narrower Recycler Access to
--                 pickup_requests
-- BioGrid MVP (GAP-021; ADR-0003 Proposed)
--
-- STATUS: Drafted. NOT applied and NOT executed anywhere. Requires 0012. Apply
-- to biogrid-dev first, right after 0012.
--
--   A) get_my_waiting_notice(): while the caller holds an offer, tells them
--      that another request is waiting nearby. Only rounded distance and zone.
--   B) A recycler reads a pickup_requests row only while (or after) it is
--      theirs. Before, holding any offer was enough, also a declined one. That
--      revealed the bin_id before acceptance, which recycler_nearby_bins turns
--      into the kitchen name, and later the id of the recycler who took it.
--      The app reads offers through RPCs, so it does not need that access.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- A. Notice under the offer (at most one row)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_waiting_notice()
RETURNS TABLE (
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

  RETURN QUERY
  SELECT
    (ROUND(e.distance_m / 100.0) * 100)::integer,
    org.zone_label
  FROM public.pickup_requests AS r
  CROSS JOIN LATERAL public.eligible_recyclers(r.id) AS e
  JOIN public.bins AS b
    ON b.id = r.bin_id
  JOIN public.organizations AS org
    ON org.id = b.org_id
  WHERE r.status = 'pending_offer'
    AND r.wait_started_at > clock_timestamp() - public.max_recycler_wait()
    AND e.recycler_id = auth.uid()
    AND NOT EXISTS (
      SELECT 1 FROM public.pickup_offers AS o
      WHERE o.request_id = r.id AND o.status = 'offered'
    )
    -- Nothing is revealed to a caller who is not answering an offer.
    AND EXISTS (
      SELECT 1 FROM public.pickup_offers AS mine
      WHERE mine.recycler_id = auth.uid()
        AND mine.status = 'offered'
        AND mine.expires_at > clock_timestamp()
    )
  ORDER BY e.distance_m, r.created_at, r.id
  LIMIT 1;
END;
$$;

COMMENT ON FUNCTION public.get_my_waiting_notice() IS
  'While the calling recycler holds an unexpired offer: rounded distance and coarse zone of the nearest other request waiting for them. No ids, names, coordinates, or qr_code.';

REVOKE ALL ON FUNCTION public.get_my_waiting_notice() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_waiting_notice() TO authenticated;

-- ----------------------------------------------------------------------------
-- B. pickup_requests: only the recycler who accepted the request
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS pickup_requests_recycler_select ON public.pickup_requests;
CREATE POLICY pickup_requests_recycler_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND accepted_by = auth.uid()
  );
