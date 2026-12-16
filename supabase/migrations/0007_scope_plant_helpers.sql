-- ============================================================================
-- Migration 0007: Scope the Plant Policy Helpers to the Plant Role
-- BioGrid MVP (GAP-009, GAP-021; ADR-0002 appendix)
--
-- STATUS: Drafted. NOT applied. Requires 0006. Apply to biogrid-dev first, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes.
--
-- 0006 describes its helpers as answering only about the caller. That was not
-- true for two of them: bin_arriving_for_plant(uuid) and
-- request_has_batch(uuid) did not check the caller, so any authenticated user
-- could call them via RPC with a known id and learn whether that bin or
-- request has a batch (e.g. a recycler with a bin_id from
-- recycler_nearby_bins). Only a boolean was exposed, never rows or locations.
--
-- Fix: both return the real value only when current_user_role() = 'plant', and
-- false for every other role. COALESCE makes a caller without a profile (NULL
-- role) receive false instead of NULL.
--
-- The policies that use them (bins_plant_arriving_select and
-- pickup_requests_plant_select) already require the plant role, so table
-- access does not change.
-- ============================================================================

-- Plant caller only: the bin has at least one pickup request with a batch.
CREATE OR REPLACE FUNCTION public.bin_arriving_for_plant(p_bin_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT COALESCE(public.current_user_role() = 'plant', false)
    AND EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      JOIN public.batches AS b ON b.request_id = r.id
      WHERE r.bin_id = p_bin_id
    );
$$;

-- Plant caller only: the request has a batch.
CREATE OR REPLACE FUNCTION public.request_has_batch(p_request_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT COALESCE(public.current_user_role() = 'plant', false)
    AND EXISTS (
      SELECT 1
      FROM public.batches AS b
      WHERE b.request_id = p_request_id
    );
$$;

REVOKE ALL ON FUNCTION public.bin_arriving_for_plant(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_has_batch(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.bin_arriving_for_plant(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_has_batch(uuid) TO authenticated;
