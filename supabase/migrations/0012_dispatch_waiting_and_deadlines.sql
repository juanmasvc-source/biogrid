-- ============================================================================
-- Migration 0012: One Offer per Recycler, Waiting Queue, Pickup Deadline,
--                 Release, and Shift-End Decline
-- BioGrid MVP (GAP-002, GAP-021, GAP-024; ADR-0003 Proposed)
--
-- STATUS: Drafted. NOT applied and NOT executed anywhere. Requires 0001-0004,
-- 0006, 0010 and 0011. Apply to biogrid-dev first together with 0013, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes. Apply it BEFORE using the app version that ships with it.
--
--   A) A recycler holds at most one pending offer, and none while they have an
--      accepted pickup.
--   B) When every eligible recycler is busy, the request waits without an
--      offer (at most max_recycler_wait()) and is retried. With no eligible
--      recycler it still expires at once, as before.
--   C) An accepted pickup has a deadline (pickup_window()). When it passes, or
--      the recycler releases the pickup, the request starts a new dispatch
--      round that excludes that recycler.
--   D) Ending the shift declines the pending offer on the server.
--   E) process_expired_offers() (same name, so the 0005 cron job is unchanged)
--      now closes every overdue state: offers, pickups, and waits.
--
-- LOCKING (extends invariant 8 of 0004):
--   1. pickup_requests first, then pickup_offers.
--   2. A transaction that already holds one request lock takes any further
--      request lock with SKIP LOCKED, so two transactions never wait for each
--      other's requests.
--   3. A recycler is reserved by locking their profiles row with
--      FOR NO KEY UPDATE SKIP LOCKED, never waiting. All offers are created
--      after taking that lock and checking again that the recycler is free.
--      Ending a shift locks profiles first and then waits for one request; this
--      cannot deadlock, because nobody waits for profiles while holding a
--      request. (Foreign keys take KEY SHARE, which does not conflict.)
--   4. The unique index below is the last guarantee if a future function
--      forgets rule 3.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Configuration
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pickup_window()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '2 hours';
$$;

COMMENT ON FUNCTION public.pickup_window() IS
  'Time (2 h) a recycler has to collect a pickup after accepting it.';

CREATE OR REPLACE FUNCTION public.max_recycler_wait()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '10 minutes';
$$;

COMMENT ON FUNCTION public.max_recycler_wait() IS
  'Maximum time (10 min) a request waits, per dispatch round, while every eligible recycler is busy.';

REVOKE ALL ON FUNCTION public.pickup_window() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.max_recycler_wait() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pickup_window() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.max_recycler_wait() TO authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 2. Columns (clients hold column-level INSERT/UPDATE grants from 0002, so
--    they can read these columns but never write them)
-- ----------------------------------------------------------------------------
ALTER TABLE public.pickup_requests
  ADD COLUMN IF NOT EXISTS dispatch_round integer NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS wait_started_at timestamptz,
  ADD COLUMN IF NOT EXISTS pickup_deadline timestamptz;

COMMENT ON COLUMN public.pickup_requests.dispatch_round IS
  'Search number, starting at 1. Increases when an accepted pickup is released or overdue; the offer cap and the wait limit count per round.';
COMMENT ON COLUMN public.pickup_requests.wait_started_at IS
  'First moment of this round in which every eligible recycler was busy; NULL if that has not happened.';
COMMENT ON COLUMN public.pickup_requests.pickup_deadline IS
  'Server deadline to collect the accepted pickup (accept time + pickup_window()).';

ALTER TABLE public.pickup_offers
  ADD COLUMN IF NOT EXISTS dispatch_round integer NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS released_at timestamptz;

COMMENT ON COLUMN public.pickup_offers.dispatch_round IS
  'Dispatch round of the request in which this offer was made.';
COMMENT ON COLUMN public.pickup_offers.released_at IS
  'Set when the recycler accepted this offer and later released it (declined) or missed the deadline (expired). That recycler is never offered the same request again.';

-- A recycler who declined in one round may be asked again in the next one.
ALTER TABLE public.pickup_offers
  DROP CONSTRAINT IF EXISTS pickup_offers_unique_request_recycler;
ALTER TABLE public.pickup_offers
  DROP CONSTRAINT IF EXISTS pickup_offers_unique_request_round_recycler;
ALTER TABLE public.pickup_offers
  ADD CONSTRAINT pickup_offers_unique_request_round_recycler
  UNIQUE (request_id, dispatch_round, recycler_id);

-- ----------------------------------------------------------------------------
-- 3. Clean existing rows, then enforce the new rules
--    One block, so nothing can be written between the cleanup and the index.
--    Requests left without an offer are dispatched again by the next
--    process_expired_offers() call.
-- ----------------------------------------------------------------------------
DO $cleanup$
BEGIN
  LOCK TABLE public.pickup_requests, public.pickup_offers IN SHARE ROW EXCLUSIVE MODE;

  -- Offers that can no longer be answered, or held by a recycler who already
  -- has an accepted pickup.
  UPDATE public.pickup_offers AS o
  SET status = 'expired'
  WHERE o.status = 'offered'
    AND (
      o.expires_at <= clock_timestamp()
      OR EXISTS (
        SELECT 1 FROM public.pickup_requests AS r
        WHERE r.id = o.request_id AND r.status <> 'pending_offer'
      )
      OR EXISTS (
        SELECT 1 FROM public.pickup_requests AS r
        WHERE r.accepted_by = o.recycler_id AND r.status = 'accepted'
      )
    );

  -- Several valid offers for one recycler: keep the one that expires first.
  UPDATE public.pickup_offers AS o
  SET status = 'expired'
  WHERE o.status = 'offered'
    AND EXISTS (
      SELECT 1 FROM public.pickup_offers AS other
      WHERE other.recycler_id = o.recycler_id
        AND other.status = 'offered'
        AND (other.expires_at, other.id) < (o.expires_at, o.id)
    );

  -- Pickups accepted before this migration get a full window from now.
  UPDATE public.pickup_requests AS r
  SET pickup_deadline = clock_timestamp() + public.pickup_window()
  WHERE r.status = 'accepted' AND r.pickup_deadline IS NULL;

  CREATE UNIQUE INDEX IF NOT EXISTS idx_pickup_offers_one_pending_per_recycler
    ON public.pickup_offers (recycler_id)
    WHERE status = 'offered';

  -- An accepted pickup without a deadline would block its bin forever.
  ALTER TABLE public.pickup_requests
    DROP CONSTRAINT IF EXISTS pickup_requests_accepted_has_deadline;
  ALTER TABLE public.pickup_requests
    ADD CONSTRAINT pickup_requests_accepted_has_deadline
    CHECK (status <> 'accepted' OR pickup_deadline IS NOT NULL);
END;
$cleanup$;

CREATE INDEX IF NOT EXISTS idx_pickup_requests_accepted_deadline
  ON public.pickup_requests (pickup_deadline)
  WHERE status = 'accepted';

CREATE INDEX IF NOT EXISTS idx_pickup_requests_pending_created
  ON public.pickup_requests (created_at)
  WHERE status = 'pending_offer';

-- ----------------------------------------------------------------------------
-- 4. Internal helpers (never callable by clients)
-- ----------------------------------------------------------------------------

-- Recyclers who may be offered a request, whether or not they are busy.
CREATE OR REPLACE FUNCTION public.eligible_recyclers(p_request_id uuid)
RETURNS TABLE (
  recycler_id uuid,
  distance_m  double precision
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    p.id,
    extensions.ST_Distance(rl.location, b.location)
  FROM public.pickup_requests AS r
  JOIN public.bins AS b
    ON b.id = r.bin_id
  JOIN public.recycler_locations AS rl
    ON extensions.ST_DWithin(rl.location, b.location, 5000)
  JOIN public.profiles AS p
    ON p.id = rl.user_id
  WHERE r.id = p_request_id
    AND p.role = 'recycler'
    AND p.on_shift = true
    AND rl.updated_at >= now() - public.location_max_age()
    AND NOT EXISTS (
      SELECT 1
      FROM public.pickup_offers AS prev
      WHERE prev.request_id = r.id
        AND prev.recycler_id = p.id
        AND (prev.dispatch_round = r.dispatch_round OR prev.released_at IS NOT NULL)
    );
$$;

COMMENT ON FUNCTION public.eligible_recyclers(uuid) IS
  'Internal: on-shift recyclers within 5 km with a fresh location who were not offered this request in its current round and never released it. Includes busy recyclers.';

-- Busy: holds a pending offer or an accepted pickup.
CREATE OR REPLACE FUNCTION public.recycler_is_busy(p_recycler_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
      SELECT 1 FROM public.pickup_offers AS o
      WHERE o.recycler_id = p_recycler_id AND o.status = 'offered'
    )
    OR EXISTS (
      SELECT 1 FROM public.pickup_requests AS r
      WHERE r.accepted_by = p_recycler_id AND r.status = 'accepted'
    );
$$;

COMMENT ON FUNCTION public.recycler_is_busy(uuid) IS
  'Internal: true when the recycler holds a pending offer or an accepted pickup.';

-- Creates one offer if the recycler is really free. The caller must hold the
-- lock of a pending request without an active offer. Returns NULL when the
-- recycler is busy, off shift, or being handled by another transaction.
CREATE OR REPLACE FUNCTION public.try_offer_to_recycler(
  p_request_id  uuid,
  p_recycler_id uuid,
  p_distance_m  double precision
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_round    integer;
  v_rank     integer;
  v_now      timestamptz;
  v_offer_id uuid;
BEGIN
  PERFORM 1
  FROM public.profiles AS p
  WHERE p.id = p_recycler_id
    AND p.role = 'recycler'
    AND p.on_shift = true
  FOR NO KEY UPDATE SKIP LOCKED;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  -- A new statement, so it sees everything committed before the lock.
  IF public.recycler_is_busy(p_recycler_id) THEN
    RETURN NULL;
  END IF;

  SELECT r.dispatch_round
  INTO v_round
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id;

  SELECT COALESCE(max(o.rank), 0) + 1
  INTO v_rank
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request_id;

  v_now := clock_timestamp();

  INSERT INTO public.pickup_offers (
    request_id, recycler_id, rank, dispatch_round,
    approx_distance_m, offered_at, expires_at, status
  )
  VALUES (
    p_request_id, p_recycler_id, v_rank, v_round,
    (ROUND(p_distance_m / 100.0) * 100)::integer,
    v_now, v_now + public.offer_window(), 'offered'
  )
  RETURNING id INTO v_offer_id;

  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES ('pickup_offer', v_offer_id, 'offer_created', NULL, now());

  RETURN v_offer_id;
EXCEPTION
  -- Last guarantee (locking rule 4): the recycler already has an offer.
  WHEN unique_violation THEN
    RETURN NULL;
END;
$$;

COMMENT ON FUNCTION public.try_offer_to_recycler(uuid, uuid, double precision) IS
  'Internal: reserves the recycler, checks again that they are free, and creates the offer; NULL when they are not available.';

-- ----------------------------------------------------------------------------
-- 5. Dispatcher: nearest free recycler, else wait, else expire
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dispatch_next_offer(p_request_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_status         public.request_status;
  v_round          integer;
  v_wait_started   timestamptz;
  v_active_id      uuid;
  v_active_expires timestamptz;
  v_round_offers   integer;
  v_candidate      record;
  v_offer_id       uuid;
BEGIN
  -- Request first, then offer. Re-entrant when the caller holds the lock.
  SELECT r.status, r.dispatch_round, r.wait_started_at
  INTO v_status, v_round, v_wait_started
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id
  FOR UPDATE;

  IF NOT FOUND OR v_status <> 'pending_offer' THEN
    RETURN NULL;
  END IF;

  SELECT o.id, o.expires_at
  INTO v_active_id, v_active_expires
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request_id
    AND o.status = 'offered'
  FOR UPDATE;

  IF FOUND THEN
    IF v_active_expires > clock_timestamp() THEN
      RETURN v_active_id;
    END IF;

    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE id = v_active_id;
  END IF;

  SELECT count(*)::integer
  INTO v_round_offers
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request_id
    AND o.dispatch_round = v_round;

  IF v_round_offers < public.max_offers_per_request() THEN
    FOR v_candidate IN
      SELECT e.recycler_id, e.distance_m
      FROM public.eligible_recyclers(p_request_id) AS e
      WHERE NOT public.recycler_is_busy(e.recycler_id)
      ORDER BY e.distance_m, e.recycler_id
    LOOP
      v_offer_id := public.try_offer_to_recycler(
        p_request_id, v_candidate.recycler_id, v_candidate.distance_m
      );
      IF v_offer_id IS NOT NULL THEN
        RETURN v_offer_id;
      END IF;
    END LOOP;

    -- Nobody is free. Wait only if someone eligible exists and the wait of
    -- this round is not over.
    IF EXISTS (SELECT 1 FROM public.eligible_recyclers(p_request_id))
      AND COALESCE(
        v_wait_started + public.max_recycler_wait() > clock_timestamp(),
        true
      )
    THEN
      IF v_wait_started IS NULL THEN
        UPDATE public.pickup_requests
        SET wait_started_at = clock_timestamp(),
            updated_at = now()
        WHERE id = p_request_id;

        INSERT INTO public.events (entity, entity_id, type, actor_id, at)
        VALUES ('pickup_request', p_request_id, 'waiting_for_recycler', NULL, now());
      END IF;

      RETURN NULL;
    END IF;
  END IF;

  -- Offer cap reached, nobody eligible (also when the bin has no location), or
  -- the wait is over. The status trigger logs 'status_changed:expired'.
  UPDATE public.pickup_requests
  SET status = 'expired',
      updated_at = now()
  WHERE id = p_request_id;

  RETURN NULL;
END;
$$;

COMMENT ON FUNCTION public.dispatch_next_offer(uuid) IS
  'Internal dispatcher: offers the request to the nearest free eligible recycler; if all eligible recyclers are busy it waits up to max_recycler_wait(); otherwise it marks the request expired.';

-- A recycler became free: offer them the nearest waiting request.
CREATE OR REPLACE FUNCTION public.dispatch_to_recycler(p_recycler_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_waiting  record;
BEGIN
  IF p_recycler_id IS NULL OR public.recycler_is_busy(p_recycler_id) THEN
    RETURN NULL;
  END IF;

  FOR v_waiting IN
    SELECT r.id, e.distance_m
    FROM public.pickup_requests AS r
    CROSS JOIN LATERAL public.eligible_recyclers(r.id) AS e
    WHERE r.status = 'pending_offer'
      AND r.wait_started_at > clock_timestamp() - public.max_recycler_wait()
      AND e.recycler_id = p_recycler_id
      AND NOT EXISTS (
        SELECT 1 FROM public.pickup_offers AS o
        WHERE o.request_id = r.id AND o.status = 'offered'
      )
    ORDER BY e.distance_m, r.created_at, r.id
  LOOP
    -- The caller may hold another request: never wait here (locking rule 2).
    PERFORM 1
    FROM public.pickup_requests AS r
    WHERE r.id = v_waiting.id
      AND r.status = 'pending_offer'
    FOR UPDATE SKIP LOCKED;
    CONTINUE WHEN NOT FOUND;

    -- Someone else may have offered it before this lock was taken.
    CONTINUE WHEN EXISTS (
      SELECT 1 FROM public.pickup_offers AS o
      WHERE o.request_id = v_waiting.id AND o.status = 'offered'
    );
    CONTINUE WHEN NOT EXISTS (
      SELECT 1 FROM public.eligible_recyclers(v_waiting.id) AS e
      WHERE e.recycler_id = p_recycler_id
    );

    -- NULL means the recycler is not free any more, so stop either way.
    RETURN public.try_offer_to_recycler(v_waiting.id, p_recycler_id, v_waiting.distance_m);
  END LOOP;

  RETURN NULL;
END;
$$;

COMMENT ON FUNCTION public.dispatch_to_recycler(uuid) IS
  'Internal: offers the nearest waiting request to a recycler who has just become free.';

-- Takes an accepted pickup away from its recycler and starts a new round. The
-- caller must hold the request lock and then dispatch. Returns the recycler.
CREATE OR REPLACE FUNCTION public.reopen_accepted_request(
  p_request_id   uuid,
  p_offer_status public.offer_status,
  p_event_type   text,
  p_actor_id     uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_recycler_id uuid;
BEGIN
  SELECT r.accepted_by
  INTO v_recycler_id
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id;

  UPDATE public.pickup_offers
  SET status = p_offer_status,
      released_at = clock_timestamp()
  WHERE request_id = p_request_id
    AND status = 'accepted';

  UPDATE public.pickup_requests
  SET status = 'pending_offer',
      accepted_by = NULL,
      accepted_at = NULL,
      pickup_deadline = NULL,
      wait_started_at = NULL,
      dispatch_round = dispatch_round + 1,
      updated_at = now()
  WHERE id = p_request_id;

  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES ('pickup_request', p_request_id, p_event_type, p_actor_id, now());

  RETURN v_recycler_id;
END;
$$;

COMMENT ON FUNCTION public.reopen_accepted_request(uuid, public.offer_status, text, uuid) IS
  'Internal: returns an accepted request to pending_offer in a new dispatch round and marks the offer as released.';

REVOKE ALL ON FUNCTION public.eligible_recyclers(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.recycler_is_busy(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.try_offer_to_recycler(uuid, uuid, double precision) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.dispatch_next_offer(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.dispatch_to_recycler(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.reopen_accepted_request(uuid, public.offer_status, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dispatch_next_offer(uuid) TO service_role;

-- ----------------------------------------------------------------------------
-- 6. Triggers
-- ----------------------------------------------------------------------------

-- Going back to 'pending_offer' is done by the system on behalf of whoever ran
-- the sweep, so it has no actor. A release logs its own event with the actor.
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
      CASE WHEN NEW.status IN ('expired', 'pending_offer') THEN NULL ELSE auth.uid() END,
      now()
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_requests_status_event() FROM PUBLIC, anon, authenticated;

-- As in 0004, plus: the recycler whose offer was closed is free again.
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_requests_close_offers_on_cancel()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_offer_id    uuid;
  v_recycler_id uuid;
BEGIN
  -- At most one row (idx_pickup_offers_one_pending_per_request).
  UPDATE public.pickup_offers
  SET status = 'expired'
  WHERE request_id = NEW.id
    AND status = 'offered'
  RETURNING id, recycler_id INTO v_offer_id, v_recycler_id;

  IF FOUND THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES ('pickup_offer', v_offer_id, 'offer_closed:request_cancelled', NULL, now());

    PERFORM public.dispatch_to_recycler(v_recycler_id);
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_pickup_requests_close_offers_on_cancel() FROM PUBLIC, anon, authenticated;

-- Ending the shift declines the pending offer and moves it to the next
-- recycler. An accepted pickup is kept: the recycler decides in the app.
CREATE OR REPLACE FUNCTION public.trg_fn_profiles_decline_offer_off_shift()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_offer_id   uuid;
  v_request_id uuid;
BEGIN
  -- At most one row (idx_pickup_offers_one_pending_per_recycler).
  SELECT o.id, o.request_id
  INTO v_offer_id, v_request_id
  FROM public.pickup_offers AS o
  WHERE o.recycler_id = NEW.id
    AND o.status = 'offered';

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  PERFORM 1
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
  FOR UPDATE;

  -- It may have been accepted or closed while waiting for the lock.
  UPDATE public.pickup_offers
  SET status = CASE
    WHEN expires_at <= clock_timestamp() THEN 'expired'::public.offer_status
    ELSE 'declined'::public.offer_status
  END
  WHERE id = v_offer_id
    AND status = 'offered';

  IF FOUND THEN
    INSERT INTO public.events (entity, entity_id, type, actor_id, at)
    VALUES ('pickup_offer', v_offer_id, 'offer_closed:shift_ended', auth.uid(), now());

    PERFORM public.dispatch_next_offer(v_request_id);
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fn_profiles_decline_offer_off_shift() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_profiles_decline_offer_off_shift ON public.profiles;
CREATE TRIGGER trg_profiles_decline_offer_off_shift
  AFTER UPDATE OF on_shift ON public.profiles
  FOR EACH ROW
  WHEN (OLD.on_shift = true AND NEW.on_shift = false)
  EXECUTE FUNCTION public.trg_fn_profiles_decline_offer_off_shift();

-- ----------------------------------------------------------------------------
-- 7. Recycler RPCs
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.accept_offer(p_offer_id uuid)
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

  -- request_id never changes, so it can be read without a lock.
  SELECT o.request_id
  INTO v_request_id
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id
    AND o.recycler_id = v_caller_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  SELECT r.status
  INTO v_req_status
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
  FOR UPDATE;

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
    PERFORM public.dispatch_to_recycler(v_caller_id);
    RETURN 'expired';
  END IF;

  IF v_offer_status <> 'offered' OR v_req_status <> 'pending_offer' THEN
    RETURN 'already_taken';
  END IF;

  UPDATE public.pickup_offers
  SET status = 'accepted'
  WHERE id = p_offer_id;

  UPDATE public.pickup_requests
  SET status = 'accepted',
      accepted_by = v_caller_id,
      accepted_at = now(),
      pickup_deadline = clock_timestamp() + public.pickup_window(),
      updated_at = now()
  WHERE id = v_request_id;

  RETURN 'accepted';
END;
$$;

COMMENT ON FUNCTION public.accept_offer(uuid) IS
  'Accepts the caller''s pending offer before its server deadline and starts the pickup window; returns accepted, expired, or already_taken.';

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
  v_overdue      boolean;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  SELECT o.request_id
  INTO v_request_id
  FROM public.pickup_offers AS o
  WHERE o.id = p_offer_id
    AND o.recycler_id = v_caller_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'offer not found or not addressed to caller'
      USING ERRCODE = '42501';
  END IF;

  SELECT r.status
  INTO v_req_status
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
  FOR UPDATE;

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

  IF v_offer_status <> 'offered' OR v_req_status <> 'pending_offer' THEN
    RETURN 'already_taken';
  END IF;

  v_overdue := v_expires_at <= clock_timestamp();

  UPDATE public.pickup_offers
  SET status = CASE
    WHEN v_overdue THEN 'expired'::public.offer_status
    ELSE 'declined'::public.offer_status
  END
  WHERE id = p_offer_id;

  PERFORM public.dispatch_next_offer(v_request_id);
  PERFORM public.dispatch_to_recycler(v_caller_id);

  RETURN CASE WHEN v_overdue THEN 'expired' ELSE 'declined' END;
END;
$$;

COMMENT ON FUNCTION public.decline_offer(uuid) IS
  'Declines the caller''s pending offer, moves the request to the next recycler, and offers the caller the nearest waiting request.';

-- "No puedo recoger". The id makes a late repeated call harmless: it can never
-- release a different pickup.
CREATE OR REPLACE FUNCTION public.release_pickup(p_request_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  PERFORM 1
  FROM public.pickup_requests AS r
  WHERE r.id = p_request_id
    AND r.accepted_by = v_caller_id
    AND r.status = 'accepted'
  FOR UPDATE;

  -- Same answer for an unknown id, someone else's pickup, and one that is
  -- already collected, released, or overdue.
  IF NOT FOUND THEN
    RETURN 'not_active';
  END IF;

  PERFORM public.reopen_accepted_request(
    p_request_id, 'declined', 'pickup_released', v_caller_id
  );
  PERFORM public.dispatch_next_offer(p_request_id);
  PERFORM public.dispatch_to_recycler(v_caller_id);

  RETURN 'released';
END;
$$;

COMMENT ON FUNCTION public.release_pickup(uuid) IS
  'Lets a recycler give up their accepted pickup; the request looks for another recycler in a new round. Returns released or not_active.';

-- The result gains columns, so the function has to be dropped first.
DROP FUNCTION IF EXISTS public.get_my_active_pickup();
CREATE FUNCTION public.get_my_active_pickup()
RETURNS TABLE (
  bin_label         text,
  latitude          double precision,
  longitude         double precision,
  organization_name text,
  request_id        uuid,
  pickup_deadline   timestamptz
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
    b.label,
    extensions.ST_Y(CAST(b.location AS extensions.geometry)),
    extensions.ST_X(CAST(b.location AS extensions.geometry)),
    o.name,
    r.id,
    r.pickup_deadline
  FROM public.pickup_requests AS r
  JOIN public.bins AS b
    ON b.id = r.bin_id
  JOIN public.organizations AS o
    ON o.id = b.org_id
  WHERE r.accepted_by = auth.uid()
    AND r.status = 'accepted'
    -- The exact location is only shared while the pickup is still theirs.
    AND r.pickup_deadline > clock_timestamp()
  ORDER BY r.pickup_deadline, r.id;
END;
$$;

COMMENT ON FUNCTION public.get_my_active_pickup() IS
  'Returns the exact location, labels, id, and deadline ONLY for pickups accepted by the calling recycler whose deadline has not passed (hides qr_code).';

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
  v_deadline     timestamptz;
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

  -- The shift is not checked on purpose: a recycler may end the shift and
  -- still collect the pickup they kept.
  SELECT r.id
  INTO v_request_id
  FROM public.bins AS b
  JOIN public.pickup_requests AS r
    ON r.bin_id = b.id
  WHERE b.qr_code = v_trimmed_qr
    AND r.status = 'accepted'
    AND r.accepted_by = v_caller_id;

  -- Lock the request first and check it again (NULL id: no row, not found).
  SELECT r.bin_id, r.pickup_deadline
  INTO v_bin_id, v_deadline
  FROM public.pickup_requests AS r
  WHERE r.id = v_request_id
    AND r.status = 'accepted'
    AND r.accepted_by = v_caller_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'no active accepted pickup matches scanned qr_code'
      USING ERRCODE = 'P0002';
  END IF;

  -- Raising undoes this transaction, so process_expired_offers() is what gives
  -- the request to another recycler.
  IF v_deadline <= clock_timestamp() THEN
    RAISE EXCEPTION 'the pickup deadline has passed'
      USING ERRCODE = '55000';
  END IF;

  SELECT b.qr_code
  INTO v_canonical_qr
  FROM public.bins AS b
  WHERE b.id = v_bin_id
  FOR UPDATE;

  INSERT INTO public.batches (request_id, qr_code, picked_up_at, status, updated_at)
  VALUES (v_request_id, v_canonical_qr, now(), 'in_transit', now())
  RETURNING id INTO v_batch_id;

  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES ('batch', v_batch_id, 'batch_created', v_caller_id, now());

  UPDATE public.pickup_requests
  SET status = 'collected',
      updated_at = now()
  WHERE id = v_request_id;

  UPDATE public.bins
  SET fill_level = 'empty',
      clean_confirmed = false,
      updated_at = now()
  WHERE id = v_bin_id;

  -- The recycler is free again.
  PERFORM public.dispatch_to_recycler(v_caller_id);

  RETURN v_batch_id;
END;
$$;

COMMENT ON FUNCTION public.create_batch_from_qr(text) IS
  'Validates the QR code against the caller''s accepted pickup, on or off shift and before its deadline (55000 after it), creates an in_transit batch, marks the request collected, and resets the bin.';

REVOKE ALL ON FUNCTION public.accept_offer(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.decline_offer(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.release_pickup(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_active_pickup() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_batch_from_qr(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.accept_offer(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decline_offer(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.release_pickup(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_active_pickup() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_batch_from_qr(text) TO authenticated;

-- ----------------------------------------------------------------------------
-- 8. Sweep: closes every overdue state and retries waiting requests
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.process_expired_offers()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_request_id  uuid;
  v_recycler_id uuid;
  v_freed       uuid[] := ARRAY[]::uuid[];
  v_count       integer := 0;
BEGIN
  -- a) Waits that are over. Done first, so a request whose offer is closed in
  --    step b can still be offered to someone who is free.
  FOR v_request_id IN
    SELECT r.id
    FROM public.pickup_requests AS r
    WHERE r.status = 'pending_offer'
      AND r.wait_started_at <= clock_timestamp() - public.max_recycler_wait()
      AND NOT EXISTS (
        SELECT 1 FROM public.pickup_offers AS o
        WHERE o.request_id = r.id AND o.status = 'offered'
      )
    ORDER BY r.created_at, r.id
    FOR UPDATE OF r SKIP LOCKED
  LOOP
    UPDATE public.pickup_requests AS r
    SET status = 'expired',
        updated_at = now()
    WHERE r.id = v_request_id
      AND NOT EXISTS (
        SELECT 1 FROM public.pickup_offers AS o
        WHERE o.request_id = r.id AND o.status = 'offered'
      );
    IF FOUND THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;

  -- b) Offers past their deadline.
  FOR v_request_id IN
    SELECT r.id
    FROM public.pickup_requests AS r
    WHERE r.status = 'pending_offer'
      AND EXISTS (
        SELECT 1 FROM public.pickup_offers AS o
        WHERE o.request_id = r.id
          AND o.status = 'offered'
          AND o.expires_at <= clock_timestamp()
      )
    ORDER BY r.created_at, r.id
    FOR UPDATE OF r SKIP LOCKED
  LOOP
    UPDATE public.pickup_offers
    SET status = 'expired'
    WHERE request_id = v_request_id
      AND status = 'offered'
      AND expires_at <= clock_timestamp()
    RETURNING recycler_id INTO v_recycler_id;
    IF FOUND THEN
      v_freed := array_append(v_freed, v_recycler_id);
      v_count := v_count + 1;
    END IF;
  END LOOP;

  -- c) Accepted pickups past their deadline.
  FOR v_request_id IN
    SELECT r.id
    FROM public.pickup_requests AS r
    WHERE r.status = 'accepted'
      AND r.pickup_deadline <= clock_timestamp()
    ORDER BY r.created_at, r.id
    FOR UPDATE OF r SKIP LOCKED
  LOOP
    v_recycler_id := public.reopen_accepted_request(
      v_request_id, 'expired', 'pickup_deadline_passed', NULL
    );
    v_freed := array_append(v_freed, v_recycler_id);
    v_count := v_count + 1;
  END LOOP;

  -- d) Each recycler freed above gets the nearest waiting request.
  FOREACH v_recycler_id IN ARRAY v_freed LOOP
    IF public.dispatch_to_recycler(v_recycler_id) IS NOT NULL THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;

  -- e) Every other request without an offer, oldest first.
  FOR v_request_id IN
    SELECT r.id
    FROM public.pickup_requests AS r
    WHERE r.status = 'pending_offer'
      AND NOT EXISTS (
        SELECT 1 FROM public.pickup_offers AS o
        WHERE o.request_id = r.id AND o.status = 'offered'
      )
    ORDER BY r.created_at, r.id
    FOR UPDATE OF r SKIP LOCKED
  LOOP
    IF public.dispatch_next_offer(v_request_id) IS NOT NULL THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;

  RETURN v_count;
END;
$$;

COMMENT ON FUNCTION public.process_expired_offers() IS
  'Idempotent sweep: closes overdue offers, pickups, and waits, and retries requests without an offer (oldest first). Returns how many were closed or offered. Safe for pg_cron and for authenticated fallback calls (SKIP LOCKED).';

REVOKE ALL ON FUNCTION public.process_expired_offers() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_expired_offers() TO authenticated, service_role;
