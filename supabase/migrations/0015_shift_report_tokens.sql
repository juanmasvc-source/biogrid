-- ============================================================================
-- Migration 0015: Location Reports With a Token per Shift
-- BioGrid MVP (GAP-021, GAP-025; ADR-0007)
--
-- STATUS: Drafted. NOT applied anywhere. Requires 0001-0004, 0006, 0010-0014.
-- Apply to biogrid-dev first, run supabase/tests/run_all_checks.sql, and apply
-- to production only if every check passes. Apply it BEFORE using the Android
-- app version that ships with it. The web app does not use it, and earlier app
-- versions keep working after it is applied.
--
-- WHY: Android stops the web view about a minute after the app is hidden, so
-- the location must be sent by native code, which has no login session to renew.
--
--   A) issue_report_token(): a random token for the caller's active shift. The
--      server keeps only its SHA-256. One per recycler: a new one replaces it.
--   B) report_location(token, lat, lng), for anon: writes the location of the
--      token's owner and nothing else, and answers whether the shift goes on.
--   C) The token ends with the shift (turned off, stale, or ended by signing in
--      or out), when any session turns the shift on again, and when the login
--      session that asked for it no longer exists.
--
-- anon CHANGES: until now anon had no access at all (0002). It gets USAGE on
-- schema public, which PostgREST needs, and EXECUTE on report_location() only.
-- Section 5 stops this migration if anon could reach anything else.
--
-- LOCKING: report_location() holds the token row while it writes. Every write to
-- profiles.on_shift deletes that row in a BEFORE trigger, so it waits for a
-- report in progress and only then, in the AFTER trigger of 0003, deletes the
-- location: none can be left behind after the shift. report_location() waits for
-- nothing that a shift change holds, so they cannot deadlock.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Table: no client role can read or write it
-- ----------------------------------------------------------------------------
CREATE TABLE public.shift_report_tokens (
  user_id          uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  token_hash       bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
  session_id       text NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  last_reported_at timestamptz
);

COMMENT ON TABLE public.shift_report_tokens IS
  'SHA-256 of the token that lets the Android app report the location of one recycler during one shift. Never the token itself.';

ALTER TABLE public.shift_report_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.shift_report_tokens FROM PUBLIC, anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 2. Every write to on_shift revokes the token, also turning on again
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_fn_profiles_revoke_report_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  DELETE FROM public.shift_report_tokens WHERE user_id = NEW.id;
  RETURN NEW;
END;
$$;

-- BEFORE, so it runs ahead of the location cleanup of 0003 (see LOCKING).
CREATE TRIGGER trg_profiles_revoke_report_token
  BEFORE UPDATE OF on_shift ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_profiles_revoke_report_token();

-- ----------------------------------------------------------------------------
-- 3. Issuing
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.min_report_interval()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT interval '10 seconds';
$$;

COMMENT ON FUNCTION public.min_report_interval() IS
  'report_location() writes at most once per this long (10 s). The app reports every 30 s.';

-- The shift is on, not stale, and belongs to a login session that still exists.
CREATE OR REPLACE FUNCTION public.shift_session_is_live(p_user_id uuid, p_session_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    JOIN auth.sessions AS s
      ON s.user_id = p.id
    WHERE p.id = p_user_id
      AND p.role = 'recycler'
      AND p.on_shift
      AND NOT public.shift_is_stale(p.id)
      -- NULL when the shift was turned on from the SQL Editor (0014).
      AND (p.shift_session_id IS NULL OR p.shift_session_id = p_session_id)
      AND s.id::text = p_session_id
      AND (s.not_after IS NULL OR s.not_after > now())
  );
$$;

CREATE OR REPLACE FUNCTION public.issue_report_token()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_session   text := public.current_session_id();
  v_token     text;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  -- The shift cannot change until the token is stored.
  PERFORM 1
  FROM public.profiles AS p
  WHERE p.id = v_caller_id
  FOR NO KEY UPDATE;

  IF v_session IS NULL OR NOT public.shift_session_is_live(v_caller_id, v_session) THEN
    RETURN NULL;
  END IF;

  -- 244 random bits from the server's secure generator, as 64 hex digits.
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');

  -- last_reported_at stays: a new token does not reset the frequency limit.
  INSERT INTO public.shift_report_tokens (user_id, token_hash, session_id)
  VALUES (v_caller_id, sha256(convert_to(v_token, 'UTF8')), v_session)
  ON CONFLICT (user_id) DO UPDATE
  SET token_hash = EXCLUDED.token_hash,
      session_id = EXCLUDED.session_id,
      created_at = EXCLUDED.created_at;

  RETURN v_token;
END;
$$;

COMMENT ON FUNCTION public.issue_report_token() IS
  'New report token for the caller''s active shift, replacing any earlier one; NULL when this session has no active shift.';

-- ----------------------------------------------------------------------------
-- 4. Reporting
-- ----------------------------------------------------------------------------
-- It never raises an error, so that no log quotes its arguments. Answers:
--   ok        the location was stored; with neither coordinate, nothing is
--             stored and it only says that the shift goes on
--   too_soon  the shift goes on; nothing stored (min_report_interval)
--   invalid   the shift goes on; nothing stored (out of range or half missing)
--   ended     no active shift for this token, without saying why
CREATE OR REPLACE FUNCTION public.report_location(
  p_token text,
  p_lat   double precision DEFAULT NULL,
  p_lng   double precision DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id  uuid;
  v_session  text;
  v_last     timestamptz;
BEGIN
  IF p_token IS NULL OR p_token !~ '^[0-9a-f]{64}$' THEN
    RETURN 'ended';
  END IF;

  SELECT t.user_id, t.session_id, t.last_reported_at
  INTO v_user_id, v_session, v_last
  FROM public.shift_report_tokens AS t
  WHERE t.token_hash = sha256(convert_to(p_token, 'UTF8'))
  FOR UPDATE;

  -- Checked after the lock, so a shift that has just ended is seen.
  IF NOT FOUND OR NOT public.shift_session_is_live(v_user_id, v_session) THEN
    RETURN 'ended';
  END IF;

  IF p_lat IS NULL AND p_lng IS NULL THEN
    RETURN 'ok';
  END IF;

  -- NaN and infinity are out of range too; a single NULL is not true.
  IF (p_lat BETWEEN -90 AND 90 AND p_lng BETWEEN -180 AND 180) IS NOT TRUE THEN
    RETURN 'invalid';
  END IF;

  IF v_last > clock_timestamp() - public.min_report_interval() THEN
    RETURN 'too_soon';
  END IF;

  -- The 0011 trigger stamps updated_at.
  INSERT INTO public.recycler_locations (user_id, location)
  VALUES (
    v_user_id,
    extensions.ST_SetSRID(extensions.ST_MakePoint(p_lng, p_lat), 4326)::extensions.geography
  )
  ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;

  UPDATE public.shift_report_tokens
  SET last_reported_at = clock_timestamp()
  WHERE user_id = v_user_id;

  RETURN 'ok';
END;
$$;

COMMENT ON FUNCTION public.report_location(text, double precision, double precision) IS
  'For anon with a shift token: stores the location of the token''s owner. Returns ok, too_soon, invalid, or ended.';

-- ----------------------------------------------------------------------------
-- 5. Grants, and a check that anon reaches report_location() and nothing else
-- ----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.trg_fn_profiles_revoke_report_token() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.min_report_interval() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shift_session_is_live(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.issue_report_token() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.report_location(text, double precision, double precision)
  FROM PUBLIC, authenticated;

GRANT EXECUTE ON FUNCTION public.issue_report_token() TO authenticated;
GRANT USAGE ON SCHEMA public TO anon;
GRANT EXECUTE ON FUNCTION public.report_location(text, double precision, double precision) TO anon;

DO $check$
DECLARE
  v_open text;
BEGIN
  SELECT string_agg(x.object, ', ')
  INTO v_open
  FROM (
    SELECT f.oid::regprocedure::text AS object
    FROM pg_catalog.pg_proc AS f
    WHERE f.pronamespace = 'public'::regnamespace
      AND f.oid <> 'public.report_location(text, double precision, double precision)'::regprocedure
      -- Trigger functions cannot be called directly.
      AND f.prorettype NOT IN ('trigger'::regtype, 'event_trigger'::regtype)
      AND has_function_privilege('anon', f.oid, 'EXECUTE')
    UNION ALL
    SELECT c.oid::regclass::text
    FROM pg_catalog.pg_class AS c
    WHERE c.relnamespace = 'public'::regnamespace
      AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
      AND (
        has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')
        OR has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE')
      )
  ) AS x;

  IF v_open IS NOT NULL THEN
    RAISE EXCEPTION 'STOP: anon would also reach: %', v_open;
  END IF;
  IF has_schema_privilege('anon', 'public', 'CREATE') THEN
    RAISE EXCEPTION 'STOP: anon can create objects in schema public';
  END IF;
END;
$check$;
