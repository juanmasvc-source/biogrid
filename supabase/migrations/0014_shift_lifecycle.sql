-- ============================================================================
-- Migration 0014: The Server Ends Stale Shifts
-- BioGrid MVP (GAP-021, GAP-025; ADR-0006)
--
-- STATUS: Drafted. NOT applied and NOT executed anywhere. Requires 0001-0004,
-- 0006, 0010-0013. Apply to biogrid-dev first, run
-- supabase/tests/run_all_checks.sql, and apply to production only if every
-- check passes. Apply it BEFORE using the app version that ships with it. The
-- previous app version keeps working after it is applied.
--
--   A) A shift with no sign of life for shift_timeout() (10 min) is ended: the
--      last location, or the moment it was turned on if none was sent since.
--      The pending offer is declined; an accepted pickup is kept.
--   B) process_expired_offers() does it (same name, so the 0005 cron job is
--      unchanged), and so does sync_shift(), which the app calls. Both work
--      without pg_cron.
--   C) A stale shift cannot be revived by sending a location.
--      sync_shift(true), used when the app opens, also ends a shift that has not
--      sent any location yet.
--   D) A shift belongs to the login session that turned it on; another session
--      sees 'other_device' and cannot send locations until it turns it on.
--
-- Shifts that are on when this is applied have no shift_started_at, so they are
-- kept only while their last location is recent.
--
-- LOCKING: close_stale_shift() never waits. It takes the recycler's profile and
-- then the request of their pending offer with SKIP LOCKED, so it keeps rules
-- 2 and 3 of 0012; whatever it skips is retried by the next sweep.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Configuration, columns and the login session
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.shift_timeout()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '10 minutes';
$$;

COMMENT ON FUNCTION public.shift_timeout() IS
  'A shift with no location for this long (10 min) is ended by the server.';

REVOKE ALL ON FUNCTION public.shift_timeout() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.shift_timeout() TO authenticated, service_role;

-- Clients may read their own row but never write these (column grants of 0002).
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS shift_started_at timestamptz,
  ADD COLUMN IF NOT EXISTS shift_session_id text;

COMMENT ON COLUMN public.profiles.shift_started_at IS
  'Server time of the last time the shift was turned on; NULL off shift.';
COMMENT ON COLUMN public.profiles.shift_session_id IS
  'Login session (JWT session_id) that turned the shift on; NULL off shift.';

-- NULL in the SQL Editor and in cron jobs.
CREATE OR REPLACE FUNCTION public.current_session_id()
RETURNS text
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  SELECT NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id';
$$;

CREATE OR REPLACE FUNCTION public.trg_fn_profiles_stamp_shift()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.on_shift THEN
    NEW.shift_started_at := clock_timestamp();
    NEW.shift_session_id := public.current_session_id();
  ELSE
    NEW.shift_started_at := NULL;
    NEW.shift_session_id := NULL;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_stamp_shift ON public.profiles;
CREATE TRIGGER trg_profiles_stamp_shift
  BEFORE INSERT OR UPDATE OF on_shift ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_profiles_stamp_shift();

-- ----------------------------------------------------------------------------
-- 2. Stale shifts
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.shift_is_stale(p_recycler_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    LEFT JOIN public.recycler_locations AS rl
      ON rl.user_id = p.id
    WHERE p.id = p_recycler_id
      AND p.on_shift
      -- GREATEST ignores NULL; with neither time the shift is stale.
      AND COALESCE(
        GREATEST(rl.updated_at, p.shift_started_at) < now() - public.shift_timeout(),
        true
      )
  );
$$;

-- Ends one stale shift. False when it is not stale or its rows are in use.
CREATE OR REPLACE FUNCTION public.close_stale_shift(p_recycler_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_request_id uuid;
BEGIN
  PERFORM 1
  FROM public.profiles AS p
  WHERE p.id = p_recycler_id
    AND p.role = 'recycler'
    AND p.on_shift
  FOR NO KEY UPDATE SKIP LOCKED;

  -- Checked after the lock, so a shift just turned on again is left alone.
  IF NOT FOUND OR NOT public.shift_is_stale(p_recycler_id) THEN
    RETURN false;
  END IF;

  SELECT o.request_id
  INTO v_request_id
  FROM public.pickup_offers AS o
  WHERE o.recycler_id = p_recycler_id
    AND o.status = 'offered';

  -- Locked here so the shift-end trigger below does not have to wait for it.
  IF FOUND THEN
    PERFORM 1
    FROM public.pickup_requests AS r
    WHERE r.id = v_request_id
    FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN
      RETURN false;
    END IF;
  END IF;

  -- The triggers of 0003 and 0012 delete the location and decline the offer.
  UPDATE public.profiles
  SET on_shift = false,
      updated_at = now()
  WHERE id = p_recycler_id;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.close_stale_shifts()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_recycler_id uuid;
  v_count       integer := 0;
BEGIN
  FOR v_recycler_id IN
    SELECT p.id
    FROM public.profiles AS p
    WHERE p.role = 'recycler'
      AND p.on_shift
      AND public.shift_is_stale(p.id)
    ORDER BY p.id
  LOOP
    IF public.close_stale_shift(v_recycler_id) THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;
  RETURN v_count;
END;
$$;

COMMENT ON FUNCTION public.close_stale_shifts() IS
  'Internal: ends every shift without a location for shift_timeout().';

REVOKE ALL ON FUNCTION public.current_session_id() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_fn_profiles_stamp_shift() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shift_is_stale(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.close_stale_shift(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.close_stale_shifts() FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 3. Locations are accepted only for a live shift of this session
--    (replaces the 0002 function; its policies and grants stay)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_user_on_shift()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT COALESCE(
    (
      SELECT p.on_shift
        AND NOT public.shift_is_stale(p.id)
        AND (p.shift_session_id IS NULL OR p.shift_session_id = public.current_session_id())
      FROM public.profiles AS p
      WHERE p.id = auth.uid()
    ),
    false
  );
$$;

-- ----------------------------------------------------------------------------
-- 4. What the app asks: is my shift on?
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_shift(p_reopening boolean DEFAULT false)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_on_shift  boolean;
  v_session   text;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  SELECT p.on_shift, p.shift_session_id
  INTO v_on_shift, v_session
  FROM public.profiles AS p
  WHERE p.id = v_caller_id;

  IF NOT v_on_shift THEN
    RETURN 'off';
  END IF;

  IF public.shift_is_stale(v_caller_id) THEN
    PERFORM public.close_stale_shift(v_caller_id);
    RETURN 'closed_stale';
  END IF;

  IF v_session IS NOT NULL AND v_session IS DISTINCT FROM public.current_session_id() THEN
    RETURN 'other_device';
  END IF;

  -- Reopening the app keeps a shift only if it has a recent location. A client
  -- ending its own shift may wait for locks (0012, rule 3).
  IF p_reopening AND NOT EXISTS (
    SELECT 1 FROM public.recycler_locations AS rl WHERE rl.user_id = v_caller_id
  ) THEN
    UPDATE public.profiles
    SET on_shift = false,
        updated_at = now()
    WHERE id = v_caller_id;
    RETURN 'closed_stale';
  END IF;

  RETURN 'on';
END;
$$;

COMMENT ON FUNCTION public.sync_shift(boolean) IS
  'Ends the caller''s shift if it is stale and returns on, off, closed_stale, or other_device.';

REVOKE ALL ON FUNCTION public.sync_shift(boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_shift(boolean) TO authenticated;

-- ----------------------------------------------------------------------------
-- 5. Replaced from 0012: no actor for a shift the server ends, and the sweep
--    ends stale shifts first
-- ----------------------------------------------------------------------------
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
    VALUES (
      'pickup_offer', v_offer_id, 'offer_closed:shift_ended',
      -- No actor when the server closes a stale shift for someone else's sweep.
      CASE WHEN auth.uid() = NEW.id THEN auth.uid() END,
      now()
    );

    PERFORM public.dispatch_next_offer(v_request_id);
  END IF;

  RETURN NEW;
END;
$$;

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
  -- 0) Shifts without a sign of life. First, because it takes request locks
  --    without waiting, like every step below.
  v_count := public.close_stale_shifts();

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
