-- ============================================================================
-- Migration 0006: Fix RLS Infinite Recursion (42P17) and NULL-Safe Role Guards
-- BioGrid MVP (GAP-009, GAP-021; ADR-0002 appendix)
--
-- STATUS: Drafted. NOT applied. Apply to biogrid-dev first, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes. 0001-0005 are applied and are never edited.
--
-- A) RLS recursion
--    Several 0002 policies used EXISTS subqueries on other RLS-protected
--    tables. Those subqueries are evaluated WITH the caller's RLS, so the
--    policies of the queried table run too, and some of them query back:
--      bins.bins_plant_arriving_select        -> pickup_requests, batches
--      pickup_requests.*_kitchen_*            -> bins
--      pickup_requests.*_recycler_select      -> pickup_offers
--      pickup_requests.*_plant_select         -> batches
--      pickup_offers.*_kitchen_accepted_select -> pickup_requests, bins
--      batches.*_kitchen_select               -> pickup_requests, bins
--      batches.*_recycler_select              -> pickup_requests
--    e.g. bins -> pickup_requests -> bins, pickup_requests -> pickup_offers ->
--    pickup_requests. Postgres detects the cycle when the query is planned and
--    raises 42P17 "infinite recursion detected in policy" (seen in biogrid-dev).
--
--    Fix: every cross-table lookup moves into a STABLE SECURITY DEFINER SQL
--    helper with search_path = ''. The helper runs as its owner (the owner of
--    the tables, which RLS does not apply to), so no policy is evaluated
--    inside it and the cycle is broken. Each helper returns one boolean about
--    the CALLER (never rows, ids, or coordinates), so calling it directly via
--    RPC reveals nothing the caller could not already infer. The self-check at
--    the end of this file fails the migration if any policy in public still
--    contains a subquery, or if a helper owner would be subject to RLS.
--
--    Semantics are unchanged: the 0002 subqueries only ever matched rows that
--    the same caller could see, so reading them without RLS yields the same
--    result. Roles (TO authenticated) and commands are identical to 0002.
--
-- B) NULL-safe role guards
--    `public.current_user_role() <> 'x'` is NULL for an authenticated user
--    without a profile; `IF uid IS NULL OR NULL` is not true, so the guard in
--    5 RPCs of 0004 let that user through. The bodies below are copied from
--    0004 unchanged except for `IS DISTINCT FROM` in the guard.
--    Policies and the recycler_nearby_bins view (0002) also compare
--    current_user_role(), but there a NULL result denies access (fails
--    closed), so they need no change. 0003 has no role comparisons.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- A1. Caller-scoped helpers for cross-table policy checks
-- ----------------------------------------------------------------------------

-- Bin belongs to the caller's organization.
CREATE OR REPLACE FUNCTION public.bin_in_my_org(p_bin_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.bins AS b
    WHERE b.id = p_bin_id
      AND b.org_id = public.current_user_org_id()
  );
$$;

-- Bin belongs to the caller's organization AND is ready for a pickup request
-- (fill_level = 'p80_90' and clean_confirmed = true), exactly as in 0002.
CREATE OR REPLACE FUNCTION public.bin_ready_for_request(p_bin_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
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
  );
$$;

-- Bin has at least one pickup request with a batch (arriving at the plant).
CREATE OR REPLACE FUNCTION public.bin_arriving_for_plant(p_bin_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.pickup_requests AS r
    JOIN public.batches AS b ON b.request_id = r.id
    WHERE r.bin_id = p_bin_id
  );
$$;

-- The caller holds an offer (any status) for the request.
CREATE OR REPLACE FUNCTION public.request_has_offer_for_me(p_request_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.pickup_offers AS o
    WHERE o.request_id = p_request_id
      AND o.recycler_id = auth.uid()
  );
$$;

-- The request has a batch.
CREATE OR REPLACE FUNCTION public.request_has_batch(p_request_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.batches AS b
    WHERE b.request_id = p_request_id
  );
$$;

-- The request's bin belongs to the caller's organization.
CREATE OR REPLACE FUNCTION public.request_in_my_org(p_request_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.pickup_requests AS r
    JOIN public.bins AS b ON b.id = r.bin_id
    WHERE r.id = p_request_id
      AND b.org_id = public.current_user_org_id()
  );
$$;

-- The request was accepted by the caller.
CREATE OR REPLACE FUNCTION public.request_accepted_by_me(p_request_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.pickup_requests AS r
    WHERE r.id = p_request_id
      AND r.accepted_by = auth.uid()
  );
$$;

REVOKE ALL ON FUNCTION public.bin_in_my_org(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.bin_ready_for_request(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.bin_arriving_for_plant(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_has_offer_for_me(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_has_batch(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_in_my_org(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_accepted_by_me(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.bin_in_my_org(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.bin_ready_for_request(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.bin_arriving_for_plant(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_has_offer_for_me(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_has_batch(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_in_my_org(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_accepted_by_me(uuid) TO authenticated;

-- ----------------------------------------------------------------------------
-- A2. Rewrite every recursive policy (same name, command, role, semantics)
-- ----------------------------------------------------------------------------

-- ==== bins ==================================================================
DROP POLICY IF EXISTS bins_plant_arriving_select ON public.bins;
CREATE POLICY bins_plant_arriving_select
  ON public.bins
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'plant'
    AND public.bin_arriving_for_plant(id)
  );

-- ==== pickup_requests =======================================================
DROP POLICY IF EXISTS pickup_requests_kitchen_select ON public.pickup_requests;
CREATE POLICY pickup_requests_kitchen_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND public.bin_in_my_org(bin_id)
  );

DROP POLICY IF EXISTS pickup_requests_kitchen_insert ON public.pickup_requests;
CREATE POLICY pickup_requests_kitchen_insert
  ON public.pickup_requests
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.current_user_role() = 'kitchen'
    AND created_by = auth.uid()
    AND status = 'pending_offer'
    AND accepted_by IS NULL
    AND public.bin_ready_for_request(bin_id)
  );

DROP POLICY IF EXISTS pickup_requests_kitchen_update ON public.pickup_requests;
CREATE POLICY pickup_requests_kitchen_update
  ON public.pickup_requests
  FOR UPDATE
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND status = 'pending_offer'
    AND public.bin_in_my_org(bin_id)
  )
  WITH CHECK (
    public.current_user_role() = 'kitchen'
    AND status = 'cancelled'
    AND public.bin_in_my_org(bin_id)
  );

DROP POLICY IF EXISTS pickup_requests_recycler_select ON public.pickup_requests;
CREATE POLICY pickup_requests_recycler_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND (
      accepted_by = auth.uid()
      OR public.request_has_offer_for_me(id)
    )
  );

DROP POLICY IF EXISTS pickup_requests_plant_select ON public.pickup_requests;
CREATE POLICY pickup_requests_plant_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'plant'
    AND public.request_has_batch(id)
  );

-- ==== pickup_offers =========================================================
DROP POLICY IF EXISTS pickup_offers_kitchen_accepted_select ON public.pickup_offers;
CREATE POLICY pickup_offers_kitchen_accepted_select
  ON public.pickup_offers
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND status = 'accepted'
    AND public.request_in_my_org(request_id)
  );

-- ==== batches ===============================================================
DROP POLICY IF EXISTS batches_kitchen_select ON public.batches;
CREATE POLICY batches_kitchen_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND public.request_in_my_org(request_id)
  );

DROP POLICY IF EXISTS batches_recycler_select ON public.batches;
CREATE POLICY batches_recycler_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND public.request_accepted_by_me(request_id)
  );

-- ----------------------------------------------------------------------------
-- B. NULL-safe role guards (bodies copied from 0004; only the guard changes)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.accept_offer(p_offer_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id     uuid := auth.uid();
  v_request_id    uuid;
  v_recycler_id   uuid;
  v_offer_status  public.offer_status;
  v_expires_at    timestamptz;
  v_req_status    public.request_status;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  -- Step 1: read request_id WITHOUT locking (request_id is immutable).
  SELECT o.request_id
  INTO v_request_id
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  -- Step 2: lock the parent request first (invariant 8).
  SELECT r.status
  INTO v_req_status
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
  FOR UPDATE;

  -- Step 3: lock the offer second and revalidate its current state.
  SELECT o.recycler_id, o.status, o.expires_at
  INTO v_recycler_id, v_offer_status, v_expires_at
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id
  FOR UPDATE;

  IF NOT FOUND OR v_recycler_id <> v_caller_id THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  -- Already expired by sweep, or expired right now by server clock:
  IF v_offer_status = 'expired' THEN
    RETURN 'expired';
  END IF;

  IF v_offer_status = 'offered' AND v_expires_at <= clock_timestamp() THEN
    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE id = p_offer_id;

    PERFORM public.dispatch_next_offer(v_request_id);
    RETURN 'expired';
  END IF;

  -- Offer or parent request is no longer pending (e.g., already accepted/cancelled/declined):
  IF v_offer_status <> 'offered' OR v_req_status <> 'pending_offer' THEN
    RETURN 'already_taken';
  END IF;

  -- Valid acceptance within server deadline:
  -- Status triggers log 'status_changed:accepted' on pickup_offers and pickup_requests.
  UPDATE public.pickup_offers
  SET status = 'accepted'
  WHERE id = p_offer_id;

  UPDATE public.pickup_requests
  SET status = 'accepted',
      accepted_by = v_caller_id,
      accepted_at = now(),
      updated_at = now()
  WHERE id = v_request_id;

  RETURN 'accepted';
END;
$$;

COMMENT ON FUNCTION public.accept_offer(uuid) IS
  'Allows an authenticated recycler to accept their pending offer before server expires_at; returns accepted, expired, or already_taken.';

REVOKE ALL ON FUNCTION public.accept_offer(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_offer(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.decline_offer(p_offer_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id    uuid := auth.uid();
  v_request_id   uuid;
  v_recycler_id  uuid;
  v_offer_status public.offer_status;
  v_expires_at   timestamptz;
  v_req_status   public.request_status;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  -- Step 1: read request_id WITHOUT locking (request_id is immutable).
  SELECT o.request_id
  INTO v_request_id
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  -- Step 2: lock the parent request first (invariant 8).
  SELECT r.status
  INTO v_req_status
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
  FOR UPDATE;

  -- Step 3: lock the offer second and revalidate its current state.
  SELECT o.recycler_id, o.status, o.expires_at
  INTO v_recycler_id, v_offer_status, v_expires_at
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id
  FOR UPDATE;

  IF NOT FOUND OR v_recycler_id <> v_caller_id THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  IF v_offer_status = 'expired' THEN
    RETURN 'expired';
  END IF;

  IF v_offer_status = 'offered' AND v_expires_at <= clock_timestamp() THEN
    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE id = p_offer_id;

    PERFORM public.dispatch_next_offer(v_request_id);
    RETURN 'expired';
  END IF;

  IF v_offer_status <> 'offered' OR v_req_status <> 'pending_offer' THEN
    RETURN 'already_taken';
  END IF;

  -- Mark declined (trigger logs 'status_changed:declined') and escalate immediately.
  UPDATE public.pickup_offers
  SET status = 'declined'
  WHERE id = p_offer_id;

  PERFORM public.dispatch_next_offer(v_request_id);

  RETURN 'declined';
END;
$$;

COMMENT ON FUNCTION public.decline_offer(uuid) IS
  'Allows an authenticated recycler to decline their pending offer and immediately escalates to the next closest recycler.';

REVOKE ALL ON FUNCTION public.decline_offer(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decline_offer(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_active_pickup()
RETURNS TABLE (
  bin_label         text,
  latitude          double precision,
  longitude         double precision,
  organization_name text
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
    b.label AS bin_label,
    extensions.ST_Y(CAST(b.location AS extensions.geometry)) AS latitude,
    extensions.ST_X(CAST(b.location AS extensions.geometry)) AS longitude,
    o.name AS organization_name
  FROM public.pickup_requests AS r
  JOIN public.bins AS b
    ON b.id = r.bin_id
  JOIN public.organizations AS o
    ON o.id = b.org_id
  WHERE r.accepted_by = auth.uid()
    AND r.status = 'accepted';
END;
$$;

COMMENT ON FUNCTION public.get_my_active_pickup() IS
  'Returns bin_label, exact latitude/longitude, and organization_name ONLY for pickups currently accepted by the calling recycler (hides qr_code and all unaccepted bins).';

REVOKE ALL ON FUNCTION public.get_my_active_pickup() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_active_pickup() TO authenticated;

CREATE OR REPLACE FUNCTION public.create_batch_from_qr(p_qr_code text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id    uuid := auth.uid();
  v_trimmed_qr   text := btrim(COALESCE(p_qr_code, ''));
  v_bin_id       uuid;
  v_canonical_qr text;
  v_request_id   uuid;
  v_batch_id     uuid;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  IF v_trimmed_qr = '' THEN
    RAISE EXCEPTION 'qr_code must not be empty'
      USING ERRCODE = '22023';
  END IF;

  -- Lock matching bin and caller's active accepted pickup request.
  SELECT b.id, b.qr_code, r.id
  INTO v_bin_id, v_canonical_qr, v_request_id
  FROM public.bins AS b
  JOIN public.pickup_requests AS r
    ON r.bin_id = b.id
  WHERE b.qr_code = v_trimmed_qr
    AND r.status = 'accepted'
    AND r.accepted_by = v_caller_id
  FOR UPDATE OF b, r;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'no active accepted pickup matches scanned qr_code'
      USING ERRCODE = 'P0002';
  END IF;

  -- Create traceable batch with authoritative server timestamp.
  INSERT INTO public.batches (
    request_id,
    qr_code,
    picked_up_at,
    status,
    updated_at
  )
  VALUES (
    v_request_id,
    v_canonical_qr,
    now(),
    'in_transit',
    now()
  )
  RETURNING id INTO v_batch_id;

  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES ('batch', v_batch_id, 'batch_created', v_caller_id, now());

  -- Transition pickup request to collected (trigger logs 'status_changed:collected').
  UPDATE public.pickup_requests
  SET status = 'collected',
      updated_at = now()
  WHERE id = v_request_id;

  -- Reset bin state for the next kitchen cycle (trigger logs 'fill_level_changed:empty').
  UPDATE public.bins
  SET fill_level = 'empty',
      clean_confirmed = false,
      updated_at = now()
  WHERE id = v_bin_id;

  RETURN v_batch_id;
END;
$$;

COMMENT ON FUNCTION public.create_batch_from_qr(text) IS
  'Validates QR code against an active accepted pickup for the calling recycler, creates an in_transit batch, marks request collected, and resets bin to empty.';

REVOKE ALL ON FUNCTION public.create_batch_from_qr(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_batch_from_qr(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.receive_batch(
  p_batch_id  uuid,
  p_weight_kg numeric,
  p_tare_kg   numeric DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_status    public.batch_status;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'plant' THEN
    RAISE EXCEPTION 'permission denied: plant role required'
      USING ERRCODE = '42501';
  END IF;

  IF p_weight_kg IS NULL OR p_weight_kg <= 0 THEN
    RAISE EXCEPTION 'weight_kg must be greater than zero'
      USING ERRCODE = '22023';
  END IF;

  IF p_tare_kg IS NOT NULL AND (p_tare_kg < 0 OR p_tare_kg > p_weight_kg) THEN
    RAISE EXCEPTION 'tare_kg must be non-negative and less than or equal to weight_kg'
      USING ERRCODE = '22023';
  END IF;

  SELECT b.status
  INTO v_status
  FROM public.batches AS b
  WHERE b.id = p_batch_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'batch not found'
      USING ERRCODE = 'P0002';
  END IF;

  -- A batch is received and weighed exactly once.
  IF v_status <> 'in_transit' THEN
    RAISE EXCEPTION 'batch % is not in_transit (current status: %); it cannot be received or weighed again',
      p_batch_id, v_status
      USING ERRCODE = '55000';
  END IF;

  -- Trigger logs 'status_changed:weighed' with server now().
  UPDATE public.batches
  SET arrived_at = now(),
      weight_kg = ROUND(p_weight_kg, 2),
      tare_kg = CASE WHEN p_tare_kg IS NULL THEN NULL ELSE ROUND(p_tare_kg, 2) END,
      status = 'weighed',
      updated_at = now()
  WHERE id = p_batch_id;

  RETURN p_batch_id;
END;
$$;

COMMENT ON FUNCTION public.receive_batch(uuid, numeric, numeric) IS
  'Plant-only reception and weighing function: validates weights, sets authoritative arrived_at = now(), and transitions batch to weighed.';

REVOKE ALL ON FUNCTION public.receive_batch(uuid, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.receive_batch(uuid, numeric, numeric) TO authenticated;

-- ----------------------------------------------------------------------------
-- C. Self-check: fail the whole migration if recursion could still occur
-- ----------------------------------------------------------------------------
DO $check$
DECLARE
  v_bad text;
BEGIN
  -- 1. No policy in public may contain a subquery (any table lookup must go
  --    through a SECURITY DEFINER helper).
  SELECT string_agg(p.tablename || '.' || p.policyname, ', ')
  INTO v_bad
  FROM pg_catalog.pg_policies AS p
  WHERE p.schemaname = 'public'
    AND (
      COALESCE(p.qual, '') ILIKE '%select%'
      OR COALESCE(p.with_check, '') ILIKE '%select%'
    );

  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION '0006 self-check: policies still contain subqueries: %', v_bad;
  END IF;

  -- 2. Every helper must run without RLS: its owner is a superuser, has
  --    BYPASSRLS, or owns every table it reads without FORCE ROW LEVEL SECURITY.
  SELECT string_agg(f.oid::regprocedure::text, ', ')
  INTO v_bad
  FROM pg_catalog.pg_proc AS f
  JOIN pg_catalog.pg_roles AS r ON r.oid = f.proowner
  WHERE f.oid IN (
      'public.bin_in_my_org(uuid)'::regprocedure,
      'public.bin_ready_for_request(uuid)'::regprocedure,
      'public.bin_arriving_for_plant(uuid)'::regprocedure,
      'public.request_has_offer_for_me(uuid)'::regprocedure,
      'public.request_has_batch(uuid)'::regprocedure,
      'public.request_in_my_org(uuid)'::regprocedure,
      'public.request_accepted_by_me(uuid)'::regprocedure
    )
    AND NOT (r.rolsuper OR r.rolbypassrls)
    AND EXISTS (
      SELECT 1
      FROM pg_catalog.pg_class AS c
      WHERE c.oid IN (
          'public.bins'::regclass,
          'public.pickup_requests'::regclass,
          'public.pickup_offers'::regclass,
          'public.batches'::regclass
        )
        AND (c.relowner <> f.proowner OR c.relforcerowsecurity)
    );

  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION '0006 self-check: helpers would run under RLS: %', v_bad;
  END IF;
END;
$check$;
