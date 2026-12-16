-- ============================================================================
-- SOLO PARA biogrid-dev. NUNCA EJECUTAR EN EL PROYECTO biogrid DE PRODUCCIÓN
-- ============================================================================
-- BioGrid automated SQL checks (RLS, dispatch, custody, reception).
--
-- Prerequisites: migrations 0001-0004, 0006, 0007, 0010 and 0011,
-- supabase/seed.sql, dev_setup.sql (0005 is not needed; 0008 does nothing
-- without pg_cron).
--
-- EXPECTED: 60 rows (57 check ids; R01 reports 4 rows, R01a-R01d). EVERY row
-- must PASS. Without 0011, D13-D15 and D17 fail. Without 0010, O01-O05 fail.
-- Without 0007, G06 fails. Without 0006, RLS checks fail with 42P17 (infinite
-- recursion in policy) and the G checks and Q08 fail because a user without a
-- profile passes the 0004 role guards.
-- Usage: paste the whole file into the Supabase SQL Editor and run it once.
-- The last statement returns one table: id, descripción, esperado, resultado,
-- mensaje.
--
-- How isolation works: every check runs inside its own PL/pgSQL
-- BEGIN ... EXCEPTION block (a subtransaction). It always ends by raising
-- SQLSTATE BG001, which rolls back all of its writes, its SET LOCAL ROLE and
-- its JWT claims. Only PL/pgSQL variables survive and become the result row.
-- The only objects created are session-temporary (results table and helpers).
-- Identity sequences (public.events.id) still advance; that is expected.
--
-- Id groups: P = positive controls, R = RLS isolation, D = dispatch,
--            Q = QR custody and plant reception, G = role guards for an
--            authenticated user without a profile (0006), and plant-only
--            policy helpers (0007), O = recycler offer RPCs (0010).
--
-- Limitation: one session cannot test true concurrency. D03-D06 cover the
-- "two recyclers" rule sequentially and through the unique index.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 0. Guard: the fake test users only exist in a test project
-- ----------------------------------------------------------------------------
DO $guard$
BEGIN
  IF (
    SELECT count(*)
    FROM public.profiles AS p
    JOIN auth.users AS u ON u.id = p.id
    WHERE p.id::text LIKE '99999999-0000-4000-8000-00000000000_'
      AND u.email LIKE '%@example.invalid'
  ) <> 5 THEN
    RAISE EXCEPTION 'STOP: the 5 fake test users are missing. Use biogrid-dev only, after seed.sql and dev_setup.sql.';
  END IF;
END;
$guard$;

-- ----------------------------------------------------------------------------
-- 1. Session-temporary results table and helpers
--    Helpers are only called while running as the table owner.
-- ----------------------------------------------------------------------------
DROP TABLE IF EXISTS pg_temp.bg_results;

CREATE TEMP TABLE bg_results (
  ord         integer GENERATED ALWAYS AS IDENTITY,
  id          text NOT NULL,
  descripcion text NOT NULL,
  esperado    text NOT NULL,
  resultado   text NOT NULL,
  mensaje     text
);

CREATE OR REPLACE FUNCTION pg_temp.bg_report(
  p_id text, p_desc text, p_expected text, p_ok boolean, p_msg text
)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  INSERT INTO pg_temp.bg_results (id, descripcion, esperado, resultado, mensaje)
  VALUES (p_id, p_desc, p_expected, CASE WHEN p_ok THEN 'PASS' ELSE 'FAIL' END, p_msg);
END;
$f$;

-- Sets request.jwt.claims for the current (sub)transaction only.
CREATE OR REPLACE FUNCTION pg_temp.bg_claims(p_uid uuid)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  PERFORM set_config(
    'request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text,
    true
  );
  -- Older auth.uid() definitions read this setting first.
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::text, ''), true);
END;
$f$;

-- Deterministic starting state: no active requests, only the two fake
-- recyclers on shift (with locations of the given age), Bin Alpha ready.
CREATE OR REPLACE FUNCTION pg_temp.bg_fixture(
  p_r1_age interval DEFAULT '0',
  p_r2_age interval DEFAULT '0'
)
RETURNS void
LANGUAGE plpgsql
AS $f$
DECLARE
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  PERFORM pg_temp.bg_claims(NULL);

  UPDATE public.pickup_requests
  SET status = 'cancelled'
  WHERE status IN ('pending_offer', 'accepted');

  UPDATE public.profiles SET on_shift = false
  WHERE role = 'recycler' AND id NOT IN (c_r1, c_r2);

  UPDATE public.profiles SET on_shift = true WHERE id IN (c_r1, c_r2);

  DELETE FROM public.recycler_locations WHERE user_id IN (c_r1, c_r2);

  -- FAKE DATA near Null Island: R1 ~157 m and R2 ~471 m from Bin Alpha.
  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES
    (c_r1, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now()),
    (c_r2, extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0040)'), now());

  -- The 0011 trigger stamps every write with now(), so it is switched off only
  -- while ageing the rows. Each check rolls this back with everything else.
  IF p_r1_age <> interval '0' OR p_r2_age <> interval '0' THEN
    ALTER TABLE public.recycler_locations DISABLE TRIGGER trg_recycler_locations_stamp;
    UPDATE public.recycler_locations SET updated_at = now() - p_r1_age WHERE user_id = c_r1;
    UPDATE public.recycler_locations SET updated_at = now() - p_r2_age WHERE user_id = c_r2;
    ALTER TABLE public.recycler_locations ENABLE TRIGGER trg_recycler_locations_stamp;
  END IF;

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';
END;
$f$;

-- New request for Bin Alpha (the 0004 trigger dispatches the rank-1 offer).
CREATE OR REPLACE FUNCTION pg_temp.bg_new_request()
RETURNS uuid
LANGUAGE plpgsql
AS $f$
DECLARE
  c_kitchen constant uuid := '99999999-0000-4000-8000-000000000001';
  v_id uuid;
BEGIN
  PERFORM pg_temp.bg_claims(c_kitchen);
  INSERT INTO public.pickup_requests (bin_id, created_by)
  VALUES ('22222222-2222-4222-8222-222222222201', c_kitchen)
  RETURNING id INTO v_id;
  PERFORM pg_temp.bg_claims(NULL);
  RETURN v_id;
END;
$f$;

CREATE OR REPLACE FUNCTION pg_temp.bg_offer(p_request uuid, p_rank integer)
RETURNS uuid
LANGUAGE sql
AS $f$
  SELECT o.id FROM public.pickup_offers AS o
  WHERE o.request_id = p_request AND o.rank = p_rank;
$f$;

-- Offer queue as text, for example '1:R1:expired 2:R2:offered'.
CREATE OR REPLACE FUNCTION pg_temp.bg_offers(p_request uuid)
RETURNS text
LANGUAGE sql
AS $f$
  SELECT COALESCE(
    string_agg(
      o.rank::text || ':' ||
      CASE o.recycler_id
        WHEN '99999999-0000-4000-8000-000000000002'::uuid THEN 'R1'
        WHEN '99999999-0000-4000-8000-000000000003'::uuid THEN 'R2'
        ELSE '?'
      END || ':' || o.status::text,
      ' ' ORDER BY o.rank
    ),
    'none'
  )
  FROM public.pickup_offers AS o
  WHERE o.request_id = p_request;
$f$;

-- Simulates elapsed time on the pending offers of one request.
CREATE OR REPLACE FUNCTION pg_temp.bg_age_offers(p_request uuid, p_elapsed interval)
RETURNS void
LANGUAGE sql
AS $f$
  UPDATE public.pickup_offers
  SET offered_at = offered_at - p_elapsed,
      expires_at = expires_at - p_elapsed
  WHERE request_id = p_request AND status = 'offered';
$f$;

-- In-transit batch collected by Recycler 1; returns the batch id.
CREATE OR REPLACE FUNCTION pg_temp.bg_new_batch()
RETURNS uuid
LANGUAGE plpgsql
AS $f$
DECLARE
  v_req   uuid;
  v_batch uuid;
BEGIN
  PERFORM pg_temp.bg_fixture();
  v_req := pg_temp.bg_new_request();
  PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
  PERFORM public.accept_offer(pg_temp.bg_offer(v_req, 1));
  v_batch := public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
  PERFORM pg_temp.bg_claims(NULL);
  RETURN v_batch;
END;
$f$;

-- ============================================================================
-- 2. P: positive controls (legitimate client access must work)
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.organizations
    WHERE id = '11111111-1111-4111-8111-111111111101';
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P01', 'kitchen reads its own organization', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.bins
    WHERE id = '22222222-2222-4222-8222-222222222201';
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P02', 'kitchen reads its own bin', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    UPDATE public.bins SET fill_level = 'p75', clean_confirmed = false
    WHERE id = '22222222-2222-4222-8222-222222222201';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_ok := v_n = 1;
    v_msg := format('rows updated=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P03', 'kitchen updates the fill level of its own bin', '1 row updated', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    INSERT INTO public.pickup_requests (bin_id, created_by)
    VALUES ('22222222-2222-4222-8222-222222222201', '99999999-0000-4000-8000-000000000001');
    RESET ROLE;
    SELECT id INTO v_req FROM public.pickup_requests
    WHERE bin_id = '22222222-2222-4222-8222-222222222201' AND status = 'pending_offer';
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_offers = '1:R1:offered';
    v_msg := format('offers=%s', v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P04', 'kitchen creates a pickup request for a ready bin', 'request created, offer 1:R1:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.pickup_requests WHERE id = v_req;
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P05', 'kitchen reads its own pickup request', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_n integer; v_status text; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    UPDATE public.pickup_requests SET status = 'cancelled' WHERE id = v_req;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RESET ROLE;
    SELECT status::text INTO v_status FROM public.pickup_requests WHERE id = v_req;
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_n = 1 AND v_status = 'cancelled' AND v_offers = '1:R1:expired';
    v_msg := format('rows=%s status=%s offers=%s', v_n, v_status, v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P06', 'kitchen cancels its own pending request', 'cancelled, offer closed', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.recycler_locations
    WHERE user_id = '99999999-0000-4000-8000-000000000002';
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P07', 'recycler reads its own location', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.recycler_nearby_bins
    WHERE bin_id = '22222222-2222-4222-8222-222222222201';
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P08', 'on-shift recycler sees a nearby bin in the privacy view', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.pickup_offers WHERE request_id = v_req;
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P09', 'recycler reads the offer addressed to them', '1 row', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_n integer;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.batches WHERE id = v_batch;
    v_ok := v_n = 1;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('P10', 'plant reads an in-transit batch', '1 row', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 3. R: RLS and privilege isolation
-- ============================================================================

-- R01a-R01d: anon cannot read any table or view (one block per object).
DO $t$
DECLARE
  v_ok boolean; v_msg text; v_i integer;
  c_objects constant text[] := ARRAY['organizations', 'bins', 'recycler_nearby_bins', 'events'];
BEGIN
  FOR v_i IN 1 .. array_length(c_objects, 1) LOOP
    v_ok := false;
    v_msg := NULL;
    BEGIN
      PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
      PERFORM set_config('request.jwt.claim.sub', '', true);
      SET LOCAL ROLE anon;
      EXECUTE format('SELECT 1 FROM public.%I LIMIT 1', c_objects[v_i]);
      v_msg := 'anon query succeeded';
      RAISE EXCEPTION USING ERRCODE = 'BG001';
    EXCEPTION
      WHEN SQLSTATE 'BG001' THEN NULL;
      WHEN insufficient_privilege THEN v_ok := true; v_msg := SQLSTATE || ': ' || SQLERRM;
      WHEN OTHERS THEN v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    PERFORM pg_temp.bg_report(
      'R01' || chr(96 + v_i),
      'anon cannot read public.' || c_objects[v_i],
      'ERROR 42501 permission denied',
      v_ok, v_msg
    );
  END LOOP;
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_total integer; v_n integer;
BEGIN
  BEGIN
    SELECT count(*) INTO v_total FROM public.organizations
    WHERE id = '11111111-1111-4111-8111-111111111102';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.organizations
    WHERE id = '11111111-1111-4111-8111-111111111102';
    v_ok := v_total = 1 AND v_n = 0;
    v_msg := format('exists=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R02', 'kitchen cannot see another organization', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_total integer; v_n integer;
BEGIN
  BEGIN
    SELECT count(*) INTO v_total FROM public.bins
    WHERE id = '22222222-2222-4222-8222-222222222202';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.bins
    WHERE id = '22222222-2222-4222-8222-222222222202';
    v_ok := v_total = 1 AND v_n = 0;
    v_msg := format('exists=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R03', 'kitchen cannot see another organization''s bin', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_status text; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    SELECT status::text INTO v_status FROM public.pickup_requests WHERE id = v_req;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    BEGIN
      UPDATE public.pickup_requests SET status = 'collected', updated_at = now()
      WHERE id = v_req;
      v_msg := 'update did not raise';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := v_status = 'pending_offer'
      AND COALESCE(v_state = '42501', false)
      AND v_msg LIKE '%row-level security%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R04', 'kitchen cannot set a request to collected', 'ERROR 42501 row-level security', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    UPDATE public.bins SET fill_level = 'p50', clean_confirmed = false
    WHERE id = '22222222-2222-4222-8222-222222222201';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    BEGIN
      INSERT INTO public.pickup_requests (bin_id, created_by)
      VALUES ('22222222-2222-4222-8222-222222222201', '99999999-0000-4000-8000-000000000001');
      v_msg := 'insert succeeded';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%row-level security%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R05', 'kitchen cannot request pickup of a bin that is not ready', 'ERROR 42501 row-level security', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_total integer; v_n integer;
BEGIN
  BEGIN
    SELECT count(*) INTO v_total FROM public.bins;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.bins;
    v_ok := v_total > 0 AND v_n = 0;
    v_msg := format('exist=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R06', 'recycler cannot read public.bins directly', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_total integer; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    SELECT count(*) INTO v_total FROM public.recycler_locations
    WHERE user_id = '99999999-0000-4000-8000-000000000003';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.recycler_locations
    WHERE user_id = '99999999-0000-4000-8000-000000000003';
    v_ok := v_total = 1 AND v_n = 0;
    v_msg := format('exists=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R07', 'recycler cannot see another recycler''s location', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    BEGIN
      INSERT INTO public.events (entity, entity_id, type, actor_id, at)
      VALUES (
        'bin',
        '22222222-2222-4222-8222-222222222201',
        'forged_client_event',
        '99999999-0000-4000-8000-000000000001',
        '2020-01-01T00:00:00Z'
      );
      v_msg := 'insert succeeded';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%permission denied%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R08', 'authenticated client cannot insert events', 'ERROR 42501 permission denied', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_total integer; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    SELECT count(*) INTO v_total FROM public.recycler_locations;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.recycler_locations;
    v_ok := v_total >= 2 AND v_n = 0;
    v_msg := format('exist=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R09', 'kitchen cannot see recycler locations', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000005');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.profiles;
    v_ok := v_n = 0;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R10', 'distributor (feature-flagged) sees no profiles', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_total integer; v_n integer;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    SELECT count(*) INTO v_total FROM public.batches;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000005');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.batches;
    v_ok := v_total >= 1 AND v_n = 0;
    v_msg := format('exist=%s visible=%s', v_total, v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R11', 'distributor (feature-flagged) sees no batches', '0 rows', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 4. D: dispatch, timers, mutual exclusion, escalation
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offers text;
  v_window numeric; v_dist integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offers := pg_temp.bg_offers(v_req);
    SELECT EXTRACT(EPOCH FROM (expires_at - offered_at))::numeric, approx_distance_m
    INTO v_window, v_dist
    FROM public.pickup_offers WHERE request_id = v_req AND rank = 1;
    v_ok := v_offers = '1:R1:offered'
      AND abs(v_window - 30) < 1
      AND v_dist % 100 = 0;
    v_msg := format('offers=%s window_s=%s approx_m=%s', v_offers, round(v_window, 2), v_dist);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D01', 'rank-1 offer goes to the nearest recycler', '1:R1:offered, 30 s window, rounded distance', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_n integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.get_my_active_pickup();
    v_ok := v_n = 0;
    v_msg := format('rows=%s', v_n);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D02', 'no exact bin location before accepting', '0 rows', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_state text; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.accept_offer(v_offer);
      v_msg := 'accept did not raise';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    RESET ROLE;
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := COALESCE(v_state = '42501', false) AND v_offers = '1:R1:offered';
    v_msg := format('%s | offers=%s', v_msg, v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D03', 'a second recycler cannot accept the first recycler''s offer', 'ERROR 42501, offer unchanged', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid;
  v_result text; v_mine integer; v_other integer; v_status text; v_by uuid;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_result := public.accept_offer(v_offer);
    SELECT count(*) INTO v_mine FROM public.get_my_active_pickup();
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_other FROM public.get_my_active_pickup();
    RESET ROLE;
    SELECT status::text, accepted_by INTO v_status, v_by
    FROM public.pickup_requests WHERE id = v_req;
    v_ok := v_result = 'accepted' AND v_mine = 1 AND v_other = 0
      AND v_status = 'accepted'
      AND v_by = '99999999-0000-4000-8000-000000000002';
    v_msg := format('result=%s own_rows=%s other_rows=%s status=%s', v_result, v_mine, v_other, v_status);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D04', 'addressed recycler accepts and only they get the location', 'accepted; 1 row for R1, 0 for R2', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid;
  v_retry text; v_state text; v_by uuid;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    PERFORM public.accept_offer(v_offer);
    v_retry := public.accept_offer(v_offer);
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.accept_offer(v_offer);
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    RESET ROLE;
    SELECT accepted_by INTO v_by FROM public.pickup_requests WHERE id = v_req;
    v_ok := v_retry = 'already_taken' AND v_state = '42501'
      AND v_by = '99999999-0000-4000-8000-000000000002';
    v_msg := format('retry=%s second_recycler=%s', v_retry, v_state);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D05', 'an accepted offer cannot be accepted again', 'retry already_taken; R2 42501', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    BEGIN
      INSERT INTO public.pickup_offers (request_id, recycler_id, rank, expires_at)
      VALUES (v_req, '99999999-0000-4000-8000-000000000003', 2, clock_timestamp() + interval '30 seconds');
      v_msg := 'second pending offer inserted';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '23505', false);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D06', 'only one pending offer can exist per request', 'ERROR 23505 unique violation', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.dispatch_next_offer(v_req);
      v_msg := 'call succeeded';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D07', 'client cannot call the internal dispatcher', 'ERROR 42501', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_result text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_age_offers(v_req, interval '25 seconds');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_result := public.accept_offer(v_offer);
    v_ok := v_result = 'accepted';
    v_msg := format('result=%s', v_result);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D08', 'accepting 25 s after the offer still works', 'accepted', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid;
  v_result text; v_status text; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_age_offers(v_req, interval '31 seconds');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_result := public.accept_offer(v_offer);
    RESET ROLE;
    SELECT status::text INTO v_status FROM public.pickup_requests WHERE id = v_req;
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_result = 'expired' AND v_status = 'pending_offer'
      AND v_offers = '1:R1:expired 2:R2:offered';
    v_msg := format('result=%s status=%s offers=%s', v_result, v_status, v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D09', 'accepting after 30 s fails and escalates', 'expired; 1:R1:expired 2:R2:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_result text; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_result := public.decline_offer(v_offer);
    RESET ROLE;
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_result = 'declined' AND v_offers = '1:R1:declined 2:R2:offered';
    v_msg := format('result=%s offers=%s', v_result, v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D10', 'declining escalates to the next recycler', 'declined; 1:R1:declined 2:R2:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_status text; v_offers text; v_events integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_req, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_req, 2));
    SELECT status::text INTO v_status FROM public.pickup_requests WHERE id = v_req;
    v_offers := pg_temp.bg_offers(v_req);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_req AND type = 'status_changed:expired' AND actor_id IS NULL;
    v_ok := v_status = 'expired' AND v_offers = '1:R1:declined 2:R2:declined' AND v_events = 1;
    v_msg := format('status=%s offers=%s system_events=%s', v_status, v_offers, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D11', 'request expires when every candidate declines', 'expired, system event with NULL actor', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_first integer; v_second integer; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_age_offers(v_req, interval '31 seconds');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    v_first := public.process_expired_offers();
    v_second := public.process_expired_offers();
    RESET ROLE;
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_first >= 1 AND v_second = 0 AND v_offers = '1:R1:expired 2:R2:offered';
    v_msg := format('first=%s second=%s offers=%s', v_first, v_second, v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D12', 'process_expired_offers expires, escalates, and is idempotent', 'first>=1 second=0; 1:R1:expired 2:R2:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_status text; v_offers text; v_events integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture(interval '5 minutes', interval '5 minutes');
    v_req := pg_temp.bg_new_request();
    SELECT status::text INTO v_status FROM public.pickup_requests WHERE id = v_req;
    v_offers := pg_temp.bg_offers(v_req);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_req AND type = 'status_changed:expired' AND actor_id IS NULL;
    v_ok := v_offers = 'none' AND v_status = 'expired' AND v_events = 1;
    v_msg := format('offers=%s status=%s system_events=%s', v_offers, v_status, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D13', 'a 5 min old location receives no offer (limit 3 min)', 'no offers, request expired', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture(interval '5 minutes', interval '0');
    v_req := pg_temp.bg_new_request();
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_offers = '1:R2:offered';
    v_msg := format('offers=%s', v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D14', 'a stale nearer recycler is skipped', '1:R2:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offers text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture(interval '1 minute', interval '1 minute');
    v_req := pg_temp.bg_new_request();
    v_offers := pg_temp.bg_offers(v_req);
    v_ok := v_offers = '1:R1:offered';
    v_msg := format('offers=%s', v_offers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D15', 'a 1 min old location still receives offers', '1:R1:offered', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  v_ok boolean := false; v_msg text; v_updated timestamptz; v_inserted timestamptz;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;

    -- Forged future time on an existing row, then forged past time on a new one.
    UPDATE public.recycler_locations
    SET updated_at = now() + interval '1 day'
    WHERE user_id = c_r1
    RETURNING updated_at INTO v_updated;

    DELETE FROM public.recycler_locations WHERE user_id = c_r1;
    INSERT INTO public.recycler_locations (user_id, location, updated_at)
    VALUES (
      c_r1,
      extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'),
      now() - interval '1 day'
    )
    RETURNING updated_at INTO v_inserted;
    RESET ROLE;

    v_ok := COALESCE(v_updated = now() AND v_inserted = now(), false);
    v_msg := format('after update: now()%s; after insert: now()%s',
      CASE WHEN v_updated = now() THEN '' ELSE ' + ' || (v_updated - now())::text END,
      CASE WHEN v_inserted = now() THEN '' ELSE ' + ' || (v_inserted - now())::text END);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D17', 'the server replaces a client updated_at on locations', 'now() on insert and update', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  c_kitchen constant uuid := '99999999-0000-4000-8000-000000000001';
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_offers text;
  v_closed integer; v_expired integer; v_cancelled integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    -- Run as owner with kitchen claims to test the triggers on their own
    -- (the client RLS path is covered by P06).
    PERFORM pg_temp.bg_claims(c_kitchen);
    UPDATE public.pickup_requests SET status = 'cancelled' WHERE id = v_req;
    v_offers := pg_temp.bg_offers(v_req);
    SELECT count(*) INTO v_closed FROM public.events
    WHERE entity_id = v_offer AND type = 'offer_closed:request_cancelled' AND actor_id IS NULL;
    SELECT count(*) INTO v_expired FROM public.events
    WHERE entity_id = v_offer AND type = 'status_changed:expired' AND actor_id IS NULL;
    SELECT count(*) INTO v_cancelled FROM public.events
    WHERE entity_id = v_req AND type = 'status_changed:cancelled' AND actor_id = c_kitchen;
    v_ok := v_offers = '1:R1:expired' AND v_closed = 1 AND v_expired = 1 AND v_cancelled = 1;
    v_msg := format('offers=%s closed=%s expired=%s cancelled=%s', v_offers, v_closed, v_expired, v_cancelled);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D16', 'cancelling closes the pending offer and audits it', 'offer expired, 3 audit events', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 5. Q: QR custody and plant reception
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_qr text;
  v_states text[] := ARRAY[]::text[]; v_other text; v_batches integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_req, 1));
    SET LOCAL ROLE authenticated;
    FOREACH v_qr IN ARRAY ARRAY['FAKE-BIOGRID-BIN-002', 'NOT-A-REAL-QR', '   '] LOOP
      BEGIN
        PERFORM public.create_batch_from_qr(v_qr);
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE::text;
      END;
    END LOOP;
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_other := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_other := SQLSTATE;
    END;
    RESET ROLE;
    SELECT count(*) INTO v_batches FROM public.batches WHERE request_id = v_req;
    v_ok := v_states = ARRAY['P0002', 'P0002', '22023'] AND v_other = 'P0002' AND v_batches = 0;
    v_msg := format('other_bin/unknown/blank=%s other_recycler=%s batches=%s', v_states, v_other, v_batches);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q01', 'create_batch_from_qr rejects a wrong QR or recycler', 'P0002, P0002, 22023; R2 P0002; 0 batches', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_batch uuid; v_rescan text;
  v_batch_status text; v_req_status text; v_fill text; v_clean boolean;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_req, 1));
    SET LOCAL ROLE authenticated;
    v_batch := public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_rescan := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_rescan := SQLSTATE;
    END;
    RESET ROLE;
    SELECT status::text INTO v_batch_status FROM public.batches WHERE id = v_batch;
    SELECT status::text INTO v_req_status FROM public.pickup_requests WHERE id = v_req;
    SELECT fill_level::text, clean_confirmed INTO v_fill, v_clean
    FROM public.bins WHERE id = '22222222-2222-4222-8222-222222222201';
    v_ok := v_batch_status = 'in_transit' AND v_req_status = 'collected'
      AND v_fill = 'empty' AND v_clean = false AND v_rescan = 'P0002';
    v_msg := format('batch=%s request=%s bin=%s clean=%s rescan=%s',
      v_batch_status, v_req_status, v_fill, v_clean, v_rescan);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q02', 'the correct QR creates one batch and resets the bin', 'in_transit, collected, empty; rescan P0002', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_state text;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    BEGIN
      -- "WHERE false" needs no SELECT privilege, so only UPDATE is tested.
      UPDATE public.batches SET weight_kg = 20 WHERE false;
      v_msg := 'update was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q03', 'plant cannot update batches directly', 'ERROR 42501', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_state text;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.receive_batch(v_batch, 24.50, 2.10);
      v_msg := 'reception was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q04', 'recycler cannot receive a batch', 'ERROR 42501', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_negative text; v_tare text;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.receive_batch(v_batch, -5, 0);
      v_negative := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_negative := SQLSTATE;
    END;
    BEGIN
      PERFORM public.receive_batch(v_batch, 10, 12);
      v_tare := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_tare := SQLSTATE;
    END;
    v_ok := v_negative = '22023' AND v_tare = '22023';
    v_msg := format('negative_weight=%s tare_over_weight=%s', v_negative, v_tare);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q05', 'receive_batch rejects invalid weights', 'ERROR 22023 twice', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_result uuid;
  v_status text; v_weight numeric; v_arrived timestamptz;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    v_result := public.receive_batch(v_batch, 24.50, 2.10);
    RESET ROLE;
    SELECT status::text, weight_kg, arrived_at INTO v_status, v_weight, v_arrived
    FROM public.batches WHERE id = v_batch;
    v_ok := v_result = v_batch AND v_status = 'weighed' AND v_weight = 24.50
      AND v_arrived IS NOT NULL;
    v_msg := format('status=%s weight=%s arrived=%s', v_status, v_weight, v_arrived IS NOT NULL);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q06', 'plant receives and weighs a batch', 'weighed, 24.50 kg, arrived_at set', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_state text; v_weight numeric;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    PERFORM public.receive_batch(v_batch, 24.50, 2.10);
    BEGIN
      PERFORM public.receive_batch(v_batch, 30.00, NULL);
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    RESET ROLE;
    SELECT weight_kg INTO v_weight FROM public.batches WHERE id = v_batch;
    v_ok := v_state = '55000' AND v_weight = 24.50;
    v_msg := format('second=%s weight=%s', v_state, v_weight);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q07', 'a batch cannot be received twice', 'ERROR 55000, weight unchanged', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_state text;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.receive_batch(v_batch, 24.50, 2.10);
      v_msg := 'reception was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('Q08', 'a user without a profile cannot receive a batch', 'ERROR 42501 from the role guard', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 6. G: role guards reject an authenticated user without a profile (0006),
--    and plant-only helpers reveal nothing to other callers (0007, G06)
--    G01-G05 each expect the guard's own 42501 "... role required" error, not a
--    foreign key error or an "offer not found" error from later code.
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text;
BEGIN
  BEGIN
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.accept_offer(gen_random_uuid());
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G01', 'user without a profile cannot call accept_offer', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text;
BEGIN
  BEGIN
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.decline_offer(gen_random_uuid());
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G02', 'user without a profile cannot call decline_offer', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text; v_n integer;
BEGIN
  BEGIN
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      SELECT count(*) INTO v_n FROM public.get_my_active_pickup();
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G03', 'user without a profile cannot call get_my_active_pickup', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G04', 'user without a profile cannot call create_batch_from_qr', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text; v_batch uuid;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.receive_batch(v_batch, 24.50, 2.10);
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G05', 'user without a profile cannot call receive_batch', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

-- G06: the bin and the request really have a batch, so only the role decides.
DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_batch uuid; v_req uuid; v_bin uuid;
  v_r_bin boolean; v_r_req boolean;
  v_n_bin boolean; v_n_req boolean;
  v_p_bin boolean; v_p_req boolean;
  v_p_bin_none boolean; v_p_req_none boolean;
BEGIN
  BEGIN
    v_batch := pg_temp.bg_new_batch();
    SELECT r.id, r.bin_id INTO v_req, v_bin
    FROM public.batches AS b
    JOIN public.pickup_requests AS r ON r.id = b.request_id
    WHERE b.id = v_batch;

    -- Recycler 1 (who collected this batch) calls both helpers directly.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_r_bin := public.bin_arriving_for_plant(v_bin);
    v_r_req := public.request_has_batch(v_req);
    RESET ROLE;

    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    v_n_bin := public.bin_arriving_for_plant(v_bin);
    v_n_req := public.request_has_batch(v_req);
    RESET ROLE;

    -- Plant gets the real value: true here, false for unknown ids.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    v_p_bin := public.bin_arriving_for_plant(v_bin);
    v_p_req := public.request_has_batch(v_req);
    v_p_bin_none := public.bin_arriving_for_plant(gen_random_uuid());
    v_p_req_none := public.request_has_batch(gen_random_uuid());
    RESET ROLE;

    -- IS FALSE / IS TRUE: a NULL result is a failure.
    v_ok := v_r_bin IS FALSE AND v_r_req IS FALSE
      AND v_n_bin IS FALSE AND v_n_req IS FALSE
      AND v_p_bin IS TRUE AND v_p_req IS TRUE
      AND v_p_bin_none IS FALSE AND v_p_req_none IS FALSE;
    v_msg := format(
      'recycler %s/%s; no profile %s/%s; plant %s/%s; plant unknown id %s/%s',
      COALESCE(v_r_bin::text, 'NULL'), COALESCE(v_r_req::text, 'NULL'),
      COALESCE(v_n_bin::text, 'NULL'), COALESCE(v_n_req::text, 'NULL'),
      COALESCE(v_p_bin::text, 'NULL'), COALESCE(v_p_req::text, 'NULL'),
      COALESCE(v_p_bin_none::text, 'NULL'), COALESCE(v_p_req_none::text, 'NULL')
    );
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G06', 'plant-only helpers answer only the plant', 'recycler and no profile false; plant real value', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 7. O: recycler offer lookup and server clock (0010)
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_row record; v_keys text;
  v_offer uuid; v_expires timestamptz; v_dist integer; v_zone text;
  v_n integer; v_other integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();
    SELECT o.id, o.expires_at, o.approx_distance_m
    INTO v_offer, v_expires, v_dist
    FROM public.pickup_offers AS o
    WHERE o.request_id = v_req AND o.rank = 1;
    SELECT org.zone_label INTO v_zone
    FROM public.organizations AS org
    WHERE org.id = '11111111-1111-4111-8111-111111111101';

    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.get_my_pending_offer();
    SELECT * INTO v_row FROM public.get_my_pending_offer();
    RESET ROLE;

    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_other FROM public.get_my_pending_offer();
    RESET ROLE;

    -- The exact column list proves that nothing else is exposed.
    SELECT string_agg(k, ',' ORDER BY k) INTO v_keys
    FROM jsonb_object_keys(to_jsonb(v_row)) AS k;

    v_ok := v_n = 1 AND v_other = 0
      AND v_row.offer_id = v_offer AND v_row.expires_at = v_expires
      AND v_row.approx_distance_m = v_dist AND v_row.zone_label = v_zone
      AND v_keys = 'approx_distance_m,expires_at,offer_id,zone_label';
    v_msg := format('R1 rows=%s, R2 rows=%s, distance=%s, zone=%s, columns=%s',
      v_n, v_other, v_row.approx_distance_m, v_row.zone_label, v_keys);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('O01', 'only the addressed recycler sees their pending offer', '1 row for R1, 0 for R2, 4 safe columns', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_before integer; v_after integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_req := pg_temp.bg_new_request();

    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_before FROM public.get_my_pending_offer();
    RESET ROLE;

    -- Past its deadline, but not yet closed by process_expired_offers().
    PERFORM pg_temp.bg_age_offers(v_req, interval '31 seconds');

    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_after FROM public.get_my_pending_offer();
    RESET ROLE;

    v_ok := v_before = 1 AND v_after = 0;
    v_msg := format('before=%s, after deadline=%s', v_before, v_after);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('O02', 'recycler does not see an offer past its deadline', '1 row before, 0 after', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text; v_n integer;
BEGIN
  BEGIN
    -- Kitchen user.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    BEGIN
      SELECT count(*) INTO v_n FROM public.get_my_pending_offer();
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('O03', 'kitchen cannot call get_my_pending_offer', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text; v_n integer;
BEGIN
  BEGIN
    -- Authenticated user that has no row in public.profiles.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-0000000000ff');
    SET LOCAL ROLE authenticated;
    BEGIN
      SELECT count(*) INTO v_n FROM public.get_my_pending_offer();
      v_msg := 'call was allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
      v_msg := SQLSTATE || ': ' || SQLERRM;
    END;
    v_ok := COALESCE(v_state = '42501', false) AND v_msg LIKE '%role required%';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('O04', 'user without a profile cannot call get_my_pending_offer', 'ERROR 42501 role required', v_ok, v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_state text; v_time timestamptz;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_time := public.server_time();
    RESET ROLE;

    PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
    PERFORM set_config('request.jwt.claim.sub', '', true);
    SET LOCAL ROLE anon;
    BEGIN
      PERFORM public.server_time();
      v_state := 'allowed';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    RESET ROLE;

    v_ok := COALESCE(v_time = now(), false) AND v_state = '42501';
    v_msg := format('authenticated matches now()=%s, anon=%s', v_time = now(), v_state);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('O05', 'server_time is for signed-in users only', 'now() for authenticated; anon 42501', v_ok, v_msg);
END;
$t$;

-- ============================================================================
-- 8. Result table (must stay the last statement)
-- ============================================================================
SELECT
  r.id,
  r.descripcion AS "descripción",
  r.esperado,
  r.resultado,
  r.mensaje
FROM pg_temp.bg_results AS r
ORDER BY r.ord;
