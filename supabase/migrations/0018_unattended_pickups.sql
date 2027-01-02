-- ============================================================================
-- Migration 0018: Unattended Pickups for the Plant Screen
-- BioGrid MVP (GAP-002, GAP-021; ADR-0011 Proposed)
--
-- STATUS when written: drafted, not applied. Requires 0001-0004, 0006, 0012,
-- 0014 and 0017. Apply to biogrid-dev first, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes. It adds one read-only function: no table, policy, or existing
-- function changes, so earlier app versions keep working. Apply it BEFORE
-- merging the app version that ships with it: until then, the plant screen
-- cannot load its new list and the kitchen would read that the team can see
-- the case.
--
-- get_unattended_pickups(): one row per bin whose last request ended without a
-- recycler ('expired'), for the team that runs the plant screen in the field
-- test.
--
-- A request becomes 'expired' only in dispatch_next_offer() (0012) and in step
-- (a) of process_expired_offers() (0014): nobody eligible (at once, inside the
-- kitchen's INSERT), every eligible recycler asked in the round, 5 offers in
-- the round, or 10 minutes waiting for busy recyclers. An expired OFFER does
-- not expire its request while somebody else can be asked.
--
-- A case leaves the list when the bin has a new request, or when it was
-- emptied: collected with the QR, or marked 'empty' by the kitchen because it
-- was taken some other way.
-- ============================================================================

CREATE FUNCTION public.get_unattended_pickups()
RETURNS TABLE (
  request_id        uuid,
  organization_name text,
  bin_label         text,
  requested_at      timestamptz,
  attempts          integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'plant' THEN
    RAISE EXCEPTION 'permission denied: plant role required'
      USING ERRCODE = '42501';
  END IF;

  -- One statement, so the whole list comes from a single snapshot.
  RETURN QUERY
  SELECT
    latest.id,
    org.name,
    b.label,
    latest.created_at,
    (
      SELECT count(*)::integer
      FROM public.pickup_requests AS r
      WHERE r.bin_id = b.id
        AND r.status = 'expired'
        AND r.created_at > attended.at
    )
  FROM public.bins AS b
  JOIN public.organizations AS org
    ON org.id = b.org_id
  CROSS JOIN LATERAL (
    SELECT r.id, r.created_at
    FROM public.pickup_requests AS r
    WHERE r.bin_id = b.id
      AND r.status = 'expired'
    ORDER BY r.created_at DESC, r.id DESC
    LIMIT 1
  ) AS latest
  -- Last time somebody attended the bin. Earlier attempts do not count.
  CROSS JOIN LATERAL (
    SELECT GREATEST(
      '-infinity'::timestamptz,
      (
        SELECT max(e.at)
        FROM public.events AS e
        WHERE e.entity = 'bin'
          AND e.entity_id = b.id
          AND e.type = 'fill_level_changed:empty'
      ),
      (
        SELECT max(r.updated_at)
        FROM public.pickup_requests AS r
        WHERE r.bin_id = b.id
          AND r.status IN ('collected', 'rejected_contaminated')
      )
    ) AS at
  ) AS attended
  WHERE latest.created_at > attended.at
    AND NOT EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      WHERE r.bin_id = b.id
        AND (
          -- created_at is the start of the transaction. A request that waited
          -- for another one of the same bin can be newer and carry an earlier
          -- time, so an active request counts whatever its time.
          r.status IN ('pending_offer', 'accepted')
          OR r.created_at > latest.created_at
        )
    )
  ORDER BY latest.created_at, latest.id;
END;
$$;

COMMENT ON FUNCTION public.get_unattended_pickups() IS
  'Plant only: bins whose last request ended without a recycler, oldest first, with the kitchen name, bin label, time of that request, and consecutive unattended requests. No coordinates, zone, qr_code, user ids, or contact data.';

REVOKE ALL ON FUNCTION public.get_unattended_pickups() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_unattended_pickups() TO authenticated;
