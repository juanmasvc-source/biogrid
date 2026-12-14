-- ============================================================================
-- Migration 0004: Server-Authoritative Dispatch, Event Triggers, QR Custody,
--                 and Centralized Plant Reception Functions
-- BioGrid MVP (GAP-002, GAP-007, GAP-009, GAP-010, GAP-011, GAP-021, GAP-024)
--
-- Security invariants:
--   1. Every function is SECURITY DEFINER with SET search_path = ''.
--   2. Every object reference is fully schema-qualified.
--   3. REVOKE ALL FROM PUBLIC, anon on every function; GRANT EXECUTE only to
--      the minimum required role(s).
--   4. Every timestamp comes exclusively from server now(); never from client
--      parameters.
--   5. public.events rows are written solely by these functions and triggers.
--   6. Direct client UPDATE on public.batches is revoked in favor of
--      public.receive_batch() so arrived_at cannot be forged.
--   7. pg_cron job scheduling (expired-offer sweep & 24 h location purge) is
--      intentionally deferred to migration 0005.
--   8. Single lock order in every function: pickup_requests row FOR UPDATE
--      first, then pickup_offers row(s) FOR UPDATE (deadlock avoidance).
--   9. System-originated events (offer_created, offer expirations, escalation
--      exhaustion, cancellation closures) store actor_id = NULL; only
--      human-initiated transitions store auth.uid().
--  10. Offer deadlines use clock_timestamp(), not now(): now() is frozen at
--      the start of the transaction, so a long transaction (or a cron sweep)
--      could accept an already-expired offer or start a 30 s window late.
--      offered_at/expires_at are set and every comparison against expires_at
--      is made with the real wall-clock time.
--
-- Migration policy: 0001-0003 are applied in Supabase and are never edited;
-- this file (0004) is not applied yet and is corrected in place.
--
-- Enum note:
--   Existing enums from 0001 already contain all required states:
--     - public.offer_status:   'offered' (pending state), 'accepted', 'declined', 'expired'
--     - public.request_status: 'pending_offer', 'accepted', 'collected', 'expired' (terminal unassigned),
--                              'rejected_contaminated', 'cancelled'
--     - public.batch_status:   'in_transit', 'arrived', 'weighed', 'fed_to_digester', 'disputed_contaminated'
--   No ALTER TYPE is required.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0. Schema Additions & Sequential Offer Uniqueness
-- ----------------------------------------------------------------------------
ALTER TABLE public.pickup_requests
  ADD COLUMN IF NOT EXISTS accepted_at timestamptz;

COMMENT ON COLUMN public.pickup_requests.accepted_at IS
  'Server-authoritative timestamp set by public.accept_offer() when a recycler accepts.';

-- System-originated events require a nullable actor. public.events.actor_id is
-- already nullable in 0001; DROP NOT NULL is idempotent and documents intent.
ALTER TABLE public.events
  ALTER COLUMN actor_id DROP NOT NULL;

COMMENT ON COLUMN public.events.actor_id IS
  'Human actor (auth.uid()) for user-initiated events; NULL for system-originated events (dispatch, expiry, escalation, cancellation closure).';

-- Enforce strictly one active pending ('offered') offer per pickup_request at any time.
CREATE UNIQUE INDEX IF NOT EXISTS idx_pickup_offers_one_pending_per_request
  ON public.pickup_offers (request_id)
  WHERE status = 'offered';

-- ----------------------------------------------------------------------------
-- 1. Dispatch Configuration Constants
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.offer_window()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '30 seconds';
$$;

COMMENT ON FUNCTION public.offer_window() IS
  'Single-source acceptance window duration (30 s) for pickup offers.';

REVOKE ALL ON FUNCTION public.offer_window() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.offer_window() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.max_offers_per_request()
RETURNS integer
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT 5;
$$;

COMMENT ON FUNCTION public.max_offers_per_request() IS
  'Maximum sequential offers per pickup request before marking it expired (unassigned).';

REVOKE ALL ON FUNCTION public.max_offers_per_request() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.max_offers_per_request() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.location_max_age()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '15 minutes';
$$;

COMMENT ON FUNCTION public.location_max_age() IS
  'Maximum age (15 min) of a recycler location for dispatch eligibility. Older locations are ignored (backgrounded PWAs may stop reporting; see ADR-0001).';

REVOKE ALL ON FUNCTION public.location_max_age() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.location_max_age() TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 2. Internal Sequential Proximity Dispatcher
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dispatch_next_offer(p_request_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_req_id          uuid;
  v_bin_id          uuid;
  v_req_status      public.request_status;
  v_active_offer_id uuid;
  v_active_expires  timestamptz;
  v_offer_count     integer;
  v_bin_location    extensions.geography(Point, 4326);
  v_candidate_id    uuid;
  v_raw_distance_m  double precision;
  v_approx_dist_m   integer;
  v_new_offer_id    uuid;
BEGIN
  -- Lock order: request first, then offer (invariant 8). Re-entrant when the
  -- caller already holds the request lock.
  SELECT r.id, r.bin_id, r.status
  INTO v_req_id, v_bin_id, v_req_status
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id
  FOR UPDATE;

  IF NOT FOUND OR v_req_status <> 'pending_offer' THEN
    RETURN NULL;
  END IF;

  -- Guard against duplicate active offers: if a non-expired 'offered' row already
  -- exists, keep waiting; if it has already passed expires_at, expire it first.
  SELECT o.id, o.expires_at
  INTO v_active_offer_id, v_active_expires
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request_id
    AND o.status = 'offered'
  FOR UPDATE;

  IF FOUND THEN
    IF v_active_expires > clock_timestamp() THEN
      RETURN v_active_offer_id;
    END IF;

    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE id = v_active_offer_id;
  END IF;

  -- Enforce maximum escalation cap per request.
  SELECT COUNT(*)::integer
  INTO v_offer_count
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request_id;

  IF v_offer_count >= public.max_offers_per_request() THEN
    UPDATE public.pickup_requests
    SET status = 'expired',
        updated_at = now()
    WHERE id = p_request_id;

    RETURN NULL;
  END IF;

  -- Load bin geography for server-side proximity search.
  SELECT b.location
  INTO v_bin_location
  FROM public.bins AS b
  WHERE b.id = v_bin_id;

  IF v_bin_location IS NULL THEN
    UPDATE public.pickup_requests
    SET status = 'expired',
        updated_at = now()
    WHERE id = p_request_id;

    RETURN NULL;
  END IF;

  -- Pick nearest on-shift recycler within 5 km with a fresh location
  -- (<= public.location_max_age())
  -- who has not already received an offer for this request.
  SELECT
    p.id,
    extensions.ST_Distance(rl.location, v_bin_location)
  INTO
    v_candidate_id,
    v_raw_distance_m
  FROM public.profiles AS p
  JOIN public.recycler_locations AS rl
    ON rl.user_id = p.id
  WHERE p.role = 'recycler'
    AND p.on_shift = true
    AND rl.updated_at >= now() - public.location_max_age()
    AND extensions.ST_DWithin(rl.location, v_bin_location, 5000)
    AND NOT EXISTS (
      SELECT 1
      FROM public.pickup_offers AS prev
      WHERE prev.request_id = p_request_id
        AND prev.recycler_id = p.id
    )
  ORDER BY
    extensions.ST_Distance(rl.location, v_bin_location) ASC,
    p.id ASC
  LIMIT 1;

  -- Candidate queue exhausted: move request to terminal unassigned state ('expired');
  -- status-change trigger logs 'status_changed:expired' in public.events.
  IF v_candidate_id IS NULL THEN
    UPDATE public.pickup_requests
    SET status = 'expired',
        updated_at = now()
    WHERE id = p_request_id;

    RETURN NULL;
  END IF;

  v_approx_dist_m := (ROUND(v_raw_distance_m / 100.0) * 100)::integer;

  INSERT INTO public.pickup_offers (
    request_id,
    recycler_id,
    rank,
    approx_distance_m,
    offered_at,
    expires_at,
    status
  )
  VALUES (
    p_request_id,
    v_candidate_id,
    v_offer_count + 1,
    v_approx_dist_m,
    clock_timestamp(),
    clock_timestamp() + public.offer_window(),
    'offered'
  )
  RETURNING id INTO v_new_offer_id;

  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES ('pickup_offer', v_new_offer_id, 'offer_created', NULL, now());

  RETURN v_new_offer_id;
END;
$$;

COMMENT ON FUNCTION public.dispatch_next_offer(uuid) IS
  'Internal proximity dispatcher: offers pickup to nearest on-shift recycler within 5 km or marks request expired when queue/cap is exhausted.';

-- Internal only: never directly callable by anon or authenticated clients.
REVOKE ALL ON FUNCTION public.dispatch_next_offer(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dispatch_next_offer(uuid) TO service_role;

-- ----------------------------------------------------------------------------
-- 3. Audit Event & Auto-Dispatch Triggers (GAP-024)
-- ----------------------------------------------------------------------------

-- 3a. Bin fill_level change event trigger
CREATE OR REPLACE FUNCTION public.trg_fn_bins_fill_level_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.fill_level IS DISTINCT FROM NEW.fill_level THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES (
      'bin',
      NEW.id,
      'fill_level_changed:' || NEW.fill_level::text,
      auth.uid(),
      now()
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_bins_fill_level_event() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_bins_fill_level_event ON public.bins;
CREATE TRIGGER trg_bins_fill_level_event
  AFTER UPDATE OF fill_level ON public.bins
  FOR EACH ROW
  WHEN (OLD.fill_level IS DISTINCT FROM NEW.fill_level)
  EXECUTE FUNCTION public.trg_fn_bins_fill_level_event();

-- 3b. Pickup request creation trigger -> logs event + dispatches rank-1 offer
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_requests_after_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES (
    'pickup_request',
    NEW.id,
    'request_created',
    COALESCE(auth.uid(), NEW.created_by),
    now()
  );

  IF NEW.status = 'pending_offer' THEN
    PERFORM public.dispatch_next_offer(NEW.id);
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_requests_after_insert() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pickup_requests_after_insert ON public.pickup_requests;
CREATE TRIGGER trg_pickup_requests_after_insert
  AFTER INSERT ON public.pickup_requests
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_pickup_requests_after_insert();

-- 3c. Pickup request status change trigger
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_requests_status_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES (
      'pickup_request',
      NEW.id,
      'status_changed:' || NEW.status::text,
      -- 'expired' is only set by the dispatcher (system); others are human-initiated.
      CASE WHEN NEW.status = 'expired' THEN NULL ELSE auth.uid() END,
      now()
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_requests_status_event() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pickup_requests_status_event ON public.pickup_requests;
CREATE TRIGGER trg_pickup_requests_status_event
  AFTER UPDATE OF status ON public.pickup_requests
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.trg_fn_pickup_requests_status_event();

-- 3c-bis. Cancellation closes pending offers
-- The request row is already locked by the cancelling UPDATE, so offers are
-- locked second (invariant 8). Pending offers move to terminal 'expired'; the
-- offer status trigger logs 'status_changed:expired' and this function logs the
-- cause event 'offer_closed:request_cancelled' (actor_id NULL, system).
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_requests_close_offers_on_cancel()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_offer_id uuid;
BEGIN
  FOR v_offer_id IN
    SELECT o.id
    FROM public.pickup_offers AS o
    WHERE o.request_id = NEW.id
      AND o.status = 'offered'
    FOR UPDATE
  LOOP
    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE id = v_offer_id;

    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES ('pickup_offer', v_offer_id, 'offer_closed:request_cancelled', NULL, now());
  END LOOP;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_requests_close_offers_on_cancel() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pickup_requests_close_offers_on_cancel ON public.pickup_requests;
CREATE TRIGGER trg_pickup_requests_close_offers_on_cancel
  AFTER UPDATE OF status ON public.pickup_requests
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status = 'cancelled')
  EXECUTE FUNCTION public.trg_fn_pickup_requests_close_offers_on_cancel();

-- 3d. Pickup offer status change trigger
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_offers_status_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES (
      'pickup_offer',
      NEW.id,
      'status_changed:' || NEW.status::text,
      -- Offer expiry (timer, sweep, or cancellation closure) is system-originated.
      CASE WHEN NEW.status = 'expired' THEN NULL ELSE auth.uid() END,
      now()
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_offers_status_event() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pickup_offers_status_event ON public.pickup_offers;
CREATE TRIGGER trg_pickup_offers_status_event
  AFTER UPDATE OF status ON public.pickup_offers
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.trg_fn_pickup_offers_status_event();

-- 3e. Batch status change trigger
CREATE OR REPLACE FUNCTION public.trg_fn_batches_status_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES (
      'batch',
      NEW.id,
      'status_changed:' || NEW.status::text,
      auth.uid(),
      now()
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_batches_status_event() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_batches_status_event ON public.batches;
CREATE TRIGGER trg_batches_status_event
  AFTER UPDATE OF status ON public.batches
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.trg_fn_batches_status_event();

-- ----------------------------------------------------------------------------
-- 4. Recycler Accept Offer RPC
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
  IF v_caller_id IS NULL OR public.current_user_role() <> 'recycler' THEN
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

-- ----------------------------------------------------------------------------
-- 5. Recycler Decline Offer RPC
-- ----------------------------------------------------------------------------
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
  IF v_caller_id IS NULL OR public.current_user_role() <> 'recycler' THEN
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

-- ----------------------------------------------------------------------------
-- 6. Idempotent Expired-Offer Sweep (Server Job + Client Fallback)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.process_expired_offers()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_request_id uuid;
  v_offer_id   uuid;
  v_count      integer := 0;
BEGIN
  -- Lock order (invariant 8): requests first, skipping rows another worker
  -- (cron job, accept/decline RPC, client fallback) already holds.
  FOR v_request_id IN
    SELECT r.id
    FROM public.pickup_requests AS r
    WHERE r.status = 'pending_offer'
      AND EXISTS (
        SELECT 1
        FROM public.pickup_offers AS o
        WHERE o.request_id = r.id
          AND o.status = 'offered'
          AND o.expires_at <= clock_timestamp()
      )
    ORDER BY r.id
    FOR UPDATE OF r SKIP LOCKED
  LOOP
    -- Then lock the pending offer and revalidate it is still past deadline.
    SELECT o.id
    INTO v_offer_id
    FROM public.pickup_offers AS o
    WHERE o.request_id = v_request_id
      AND o.status = 'offered'
      AND o.expires_at <= clock_timestamp()
    FOR UPDATE;

    IF FOUND THEN
      -- Offer status trigger logs 'status_changed:expired' with actor_id NULL.
      UPDATE public.pickup_offers
      SET status = 'expired'
      WHERE id = v_offer_id;

      PERFORM public.dispatch_next_offer(v_request_id);
      v_count := v_count + 1;
    END IF;
  END LOOP;

  RETURN v_count;
END;
$$;

COMMENT ON FUNCTION public.process_expired_offers() IS
  'Idempotently locks pending_offer requests with a past-deadline offer (FOR UPDATE SKIP LOCKED), expires the offer, and escalates. Safe for both service_role (pg_cron) and authenticated fallback calls.';

REVOKE ALL ON FUNCTION public.process_expired_offers() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_expired_offers() TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 7. Active Pickup Destination Lookup for Accepted Recycler Only (GAP-021)
-- ----------------------------------------------------------------------------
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
  IF auth.uid() IS NULL OR public.current_user_role() <> 'recycler' THEN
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

-- ----------------------------------------------------------------------------
-- 8. QR Pickup Scan -> Batch Creation & Bin Reset (Stage 4)
-- ----------------------------------------------------------------------------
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
  IF v_caller_id IS NULL OR public.current_user_role() <> 'recycler' THEN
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

-- ----------------------------------------------------------------------------
-- 9. Centralized Plant Reception & Weighing RPC + Direct UPDATE Revocation
-- ----------------------------------------------------------------------------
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
  IF v_caller_id IS NULL OR public.current_user_role() <> 'plant' THEN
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

-- Revoke direct client writes on batches so arrived_at and weights can only
-- be written through public.receive_batch() (and batches only created through
-- public.create_batch_from_qr()). 0002 granted column-level UPDATE; it is
-- revoked explicitly here (0002 itself is applied and never edited).
REVOKE UPDATE (arrived_at, weight_kg, tare_kg, status, updated_at)
  ON public.batches FROM authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.batches FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS batches_plant_update ON public.batches;

-- Clients keep read-only access, still filtered by the 0002 RLS SELECT policies.
GRANT SELECT ON public.batches TO authenticated;
