-- ============================================================================
-- Migration 0017: Contamination Rejection at Pickup
-- BioGrid MVP (GAP-003, GAP-021, GAP-024; ADR-0010 Proposed)
--
-- STATUS: Drafted. NOT applied anywhere. Requires 0001-0004, 0006, 0010-0016.
-- Apply to biogrid-dev first, run supabase/tests/run_all_checks.sql, and apply
-- to production only if every check passes. Earlier app versions keep working
-- after it is applied. Apply it BEFORE merging the app version that ships with
-- it: that version reads the new columns on the kitchen screen.
--
--   A) pickup_requests stores why, when, and an optional short note.
--   B) reject_pickup(): the recycler who accepted closes the request as
--      rejected_contaminated. No batch is created, and the bin loses its clean
--      confirmation, so the kitchen must confirm again before asking.
--   C) bin_ready_for_request() locks the bin while a request is inserted.
--      Without it, a request sent at the same instant as a rejection (or a QR
--      collection) could pass with the confirmation that was being removed.
--
-- LOCKING (extends 0012): pickup_requests first, then bins, and both BEFORE
-- writing the new request status. An insert takes the bin lock first and may
-- then wait on idx_pickup_requests_one_active_per_bin; if the status were
-- written before locking the bin, the two could wait for each other.
-- create_batch_from_qr() (0012) already follows this order.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Columns. Clients have column-level INSERT/UPDATE grants (0002), so they
--    can read these but never write them. Who rejected is accepted_by.
-- ----------------------------------------------------------------------------
CREATE TYPE public.contamination_reason AS ENUM (
  'plastic',
  'glass',
  'metal',
  'other'
);

ALTER TABLE public.pickup_requests
  ADD COLUMN rejection_reason public.contamination_reason,
  ADD COLUMN rejection_note   text,
  ADD COLUMN rejected_at      timestamptz,
  ADD CONSTRAINT pickup_requests_rejection_complete CHECK (
    (status = 'rejected_contaminated') = (rejection_reason IS NOT NULL)
    AND (status = 'rejected_contaminated') = (rejected_at IS NOT NULL)
    AND (
      rejection_note IS NULL
      OR (
        status = 'rejected_contaminated'
        AND char_length(rejection_note) BETWEEN 1 AND 140
      )
    )
  );

COMMENT ON COLUMN public.pickup_requests.rejection_reason IS
  'Main material that made the recycler reject the bin at pickup; set only while rejected_contaminated.';
COMMENT ON COLUMN public.pickup_requests.rejection_note IS
  'Optional note about the materials (at most 140 characters), shown to the kitchen. The app asks not to write personal data (GAP-021).';
COMMENT ON COLUMN public.pickup_requests.rejected_at IS
  'Server time of the rejection.';

-- ----------------------------------------------------------------------------
-- 2. Recycler RPC. Like the QR collection, it works on or off shift and only
--    before the pickup deadline.
-- ----------------------------------------------------------------------------
CREATE FUNCTION public.reject_pickup(
  p_request_id uuid,
  p_reason     public.contamination_reason,
  p_note       text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_note      text := NULLIF(btrim(regexp_replace(p_note, '\s+', ' ', 'g')), '');
  v_status    public.request_status;
  v_bin_id    uuid;
  v_deadline  timestamptz;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  IF p_reason IS NULL THEN
    RAISE EXCEPTION 'a rejection reason is required'
      USING ERRCODE = '22023';
  END IF;

  IF char_length(v_note) > 140 THEN
    RAISE EXCEPTION 'the note is longer than 140 characters'
      USING ERRCODE = '22023';
  END IF;

  SELECT r.status, r.bin_id, r.pickup_deadline
  INTO v_status, v_bin_id, v_deadline
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id
    AND r.accepted_by = v_caller_id
  FOR UPDATE;

  -- Repeated after a lost reply: the first reason and note stay.
  IF v_status = 'rejected_contaminated' THEN
    RETURN 'rejected';
  END IF;

  -- Same answer for an unknown id, someone else's pickup, and one that is
  -- already collected, released, or overdue.
  IF v_status IS DISTINCT FROM 'accepted' OR v_deadline <= clock_timestamp() THEN
    RETURN 'not_active';
  END IF;

  PERFORM 1
  FROM public.bins AS b
  WHERE b.id = v_bin_id
  FOR NO KEY UPDATE;

  -- The 0004 trigger logs 'status_changed:rejected_contaminated' with the actor.
  UPDATE public.pickup_requests
  SET status = 'rejected_contaminated',
      rejection_reason = p_reason,
      rejection_note = v_note,
      rejected_at = clock_timestamp(),
      updated_at = now()
  WHERE id = p_request_id;

  -- Still full: only the confirmation is withdrawn.
  UPDATE public.bins
  SET clean_confirmed = false,
      updated_at = now()
  WHERE id = v_bin_id;

  -- The recycler is free again.
  PERFORM public.dispatch_to_recycler(v_caller_id);

  RETURN 'rejected';
END;
$$;

COMMENT ON FUNCTION public.reject_pickup(uuid, public.contamination_reason, text) IS
  'Lets a recycler reject their accepted pickup because of contamination: no batch, and the kitchen must confirm the bin again. Returns rejected (also when repeated) or not_active.';

REVOKE ALL ON FUNCTION public.reject_pickup(uuid, public.contamination_reason, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reject_pickup(uuid, public.contamination_reason, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- 3. Same rule as 0006, now read from the locked row. It waits for a rejection
--    or a collection in progress and then sees its result. VOLATILE because
--    PostgreSQL does not allow row locks in a STABLE function. Used only by the
--    policy pickup_requests_kitchen_insert; the grants of 0006 stay.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.bin_ready_for_request(p_bin_id uuid)
RETURNS boolean
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.bins AS b
    WHERE b.id = p_bin_id
      AND b.org_id = public.current_user_org_id()
      AND b.fill_level = 'p80_90'
      AND b.clean_confirmed = true
    FOR SHARE
  );
$$;
