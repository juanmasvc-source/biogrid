-- ============================================================================
-- Migration 0019: Late and Repeated Sends from the Offline Queue
-- BioGrid MVP (GAP-008, GAP-021; ADR-0012 Proposed)
--
-- STATUS when written: drafted, not applied. Requires 0001-0004, 0006, 0012,
-- 0014 and 0017. Apply to biogrid-dev first, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes. It only adds columns and functions, so earlier app versions
-- keep working. Apply it BEFORE merging the app version that ships with it:
-- without it, that version keeps every bin change and QR code as "pending".
--
-- The app keeps bin changes and QR codes while there is no signal, and sends
-- them later, maybe more than once. The server has to answer two questions that
-- the calls used until now cannot answer:
--
--   A) save_bin_state(): is the bin still as the kitchen saw it when it made
--      the change? A direct UPDATE cannot check the bin and its requests in one
--      step.
--   B) collect_pickup(): is this code for THIS pickup, and was it recorded
--      already? create_batch_from_qr() (0012) matches only the bin, so an old
--      code could collect a later pickup of the same bin, and repeating a
--      recorded code is an error.
--
-- No device time is used: "newer" means that the version changed.
--
-- LOCKING (0012, 0017): pickup_requests before bins. save_bin_state() locks
-- only the bin. An INSERT of a request holds that row FOR SHARE (0017), so the
-- two wait for each other's result and never see half of it.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Last change saved through save_bin_state(), to recognize a repeated send.
--    Clients have column-level UPDATE grants (0002), so they cannot write them.
-- ----------------------------------------------------------------------------
ALTER TABLE public.bins
  ADD COLUMN last_change_id uuid,
  ADD COLUMN last_change_at timestamptz;

COMMENT ON COLUMN public.bins.last_change_id IS
  'Random id given by the app to the last change saved with save_bin_state().';
COMMENT ON COLUMN public.bins.last_change_at IS
  'The updated_at written by that change. Different from updated_at when something changed the bin afterwards.';

-- ----------------------------------------------------------------------------
-- 2. Kitchen RPC
-- ----------------------------------------------------------------------------
CREATE FUNCTION public.save_bin_state(
  p_bin_id          uuid,
  p_fill_level      public.fill_level,
  p_clean_confirmed boolean,
  p_base_version    timestamptz,
  p_base_request_id uuid,
  p_change_id       uuid
)
RETURNS TABLE (outcome text, version timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_bin     record;
  v_request record;
  v_version timestamptz;
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() IS DISTINCT FROM 'kitchen' THEN
    RAISE EXCEPTION 'permission denied: kitchen role required'
      USING ERRCODE = '42501';
  END IF;

  IF p_fill_level IS NULL OR p_clean_confirmed IS NULL
    OR p_base_version IS NULL OR p_change_id IS NULL
  THEN
    RAISE EXCEPTION 'level, confirmation, base version and change id are required'
      USING ERRCODE = '22023';
  END IF;

  SELECT b.updated_at, b.last_change_id, b.last_change_at
  INTO v_bin
  FROM public.bins AS b
  WHERE b.id = p_bin_id
    AND b.org_id = public.current_user_org_id()
  FOR NO KEY UPDATE;

  -- Same answer for an unknown bin and for one of another kitchen.
  IF NOT FOUND THEN
    RAISE EXCEPTION 'permission denied: not a bin of this kitchen'
      USING ERRCODE = '42501';
  END IF;

  -- Repeated after a lost reply. It returns the version of that change, not the
  -- current one: a later change must not become the base of the next send.
  IF v_bin.last_change_id = p_change_id THEN
    RETURN QUERY SELECT 'saved'::text, v_bin.last_change_at;
    RETURN;
  END IF;

  -- Read after the lock, so a request created meanwhile is seen. An active
  -- request can have an earlier time than the last one (see 0018).
  IF EXISTS (
    SELECT 1
    FROM public.pickup_requests AS r
    WHERE r.bin_id = p_bin_id
      AND r.status IN ('pending_offer', 'accepted')
  ) THEN
    RETURN QUERY SELECT 'request_active'::text, NULL::timestamptz;
    RETURN;
  END IF;

  SELECT r.id, r.status, r.updated_at
  INTO v_request
  FROM public.pickup_requests AS r
  WHERE r.bin_id = p_bin_id
  ORDER BY r.created_at DESC
  LIMIT 1;

  IF v_bin.updated_at IS DISTINCT FROM p_base_version
    OR v_request.id IS DISTINCT FROM p_base_request_id
  THEN
    -- A collection and a rejection write the bin and the request with the same
    -- now(), which tells that they were the last thing to change the bin.
    RETURN QUERY SELECT
      CASE
        WHEN v_request.updated_at = v_bin.updated_at AND v_request.status = 'collected'
          THEN 'collected'
        WHEN v_request.updated_at = v_bin.updated_at AND v_request.status = 'rejected_contaminated'
          THEN 'rejected'
        ELSE 'changed'
      END,
      NULL::timestamptz;
    RETURN;
  END IF;

  v_version := clock_timestamp();
  -- The 0004 trigger logs 'fill_level_changed' with the actor.
  UPDATE public.bins AS b
  SET fill_level = p_fill_level,
      clean_confirmed = p_clean_confirmed,
      updated_at = v_version,
      last_change_id = p_change_id,
      last_change_at = v_version
  WHERE b.id = p_bin_id;

  RETURN QUERY SELECT 'saved'::text, v_version;
END;
$$;

COMMENT ON FUNCTION public.save_bin_state(uuid, public.fill_level, boolean, timestamptz, uuid, uuid) IS
  'Saves the level and the clean confirmation of a bin of the calling kitchen only if the bin and its last request are still the ones it saw. Returns saved (also when repeated) with the version, or request_active, collected, rejected or changed, without writing.';

REVOKE ALL ON FUNCTION public.save_bin_state(uuid, public.fill_level, boolean, timestamptz, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_bin_state(uuid, public.fill_level, boolean, timestamptz, uuid, uuid) TO authenticated;

-- ----------------------------------------------------------------------------
-- 3. Recycler RPC. create_batch_from_qr() still does the collection, so there
--    is one set of rules; earlier app versions keep calling it directly.
-- ----------------------------------------------------------------------------
CREATE FUNCTION public.collect_pickup(p_request_id uuid, p_qr_code text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_qr_code   text := btrim(COALESCE(p_qr_code, ''));
  v_request   record;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  SELECT r.status, r.pickup_deadline, r.bin_id
  INTO v_request
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id
    AND r.accepted_by = v_caller_id
  FOR UPDATE;

  -- Repeated after a lost reply, or sent twice at once: there is one batch.
  IF v_request.status = 'collected' THEN
    RETURN 'collected';
  END IF;

  -- Same answer for an unknown id, someone else's pickup, and one that was
  -- released, rejected, or given to another recycler after its deadline.
  IF v_request.status IS DISTINCT FROM 'accepted' THEN
    RETURN 'not_active';
  END IF;

  -- Only the time of arrival counts, not the time of the scan.
  IF v_request.pickup_deadline <= clock_timestamp() THEN
    RETURN 'overdue';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.bins AS b
    WHERE b.id = v_request.bin_id
      AND b.qr_code = v_qr_code
  ) THEN
    RETURN 'wrong_code';
  END IF;

  -- A bin has one active request at most, so this is the pickup locked above.
  PERFORM public.create_batch_from_qr(v_qr_code);
  RETURN 'collected';
END;
$$;

COMMENT ON FUNCTION public.collect_pickup(uuid, text) IS
  'Collects one accepted pickup of the calling recycler with the QR code of its bin. Returns collected (also when repeated, with a single batch), wrong_code, overdue or not_active.';

REVOKE ALL ON FUNCTION public.collect_pickup(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.collect_pickup(uuid, text) TO authenticated;
