-- ============================================================================
-- SOLO PARA biogrid-dev. NUNCA EJECUTAR EN EL PROYECTO biogrid DE PRODUCCIÓN
-- ============================================================================
-- BioGrid automated SQL checks (RLS, dispatch, custody, reception).
--
-- Prerequisites: migrations 0001-0004, 0006, 0007 and 0010-0019,
-- supabase/seed.sql, dev_setup.sql (0005 is not needed; 0008 does nothing
-- without pg_cron).
--
-- EXPECTED: 144 rows (141 check ids; R01 reports 4 rows, R01a-R01d). EVERY row
-- must PASS. F01-F06, G19 and G20 need 0019. U01-U08, G17 and G18 need 0018. C01-C08, G15 and G16 need 0017. N01-N07, G13 and G14 need 0016, and so do D01, D08, D09, D12, O02 and
-- S03 (60-second offers). T01-T08, G11 and G12 need 0015. S04-S11, G09, G10 and D19 need 0014. The W and L checks,
-- S01-S03, R12, G07, G08 and D18 need 0012 and 0013. Without 0011, D13-D15 and D17 fail. Without 0010, O01-O05 fail.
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
--            policy helpers (0007), O = recycler offer RPCs (0010),
--            W = one offer per recycler and waiting queue, L = pickup deadline
--            and release, S = the shift (0012-0014), T = location reports with a
--            shift token (0015), N = push notifications of offers (0016),
--            C = contamination rejection at pickup (0017), U = unattended pickups for
--            the plant screen (0018), F = late and repeated sends from the
--            offline queue (0019).
--
-- Limitation: one session cannot test true concurrency. D03-D06 cover the
-- "two recyclers" rule sequentially and through the unique index, and W01-W04
-- do the same for "one offer per recycler". For a real race see
-- docs/TEST-MATRIX.md, section 6.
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

  -- The location too: a bin moved for a trial in biogrid-dev must not fail the
  -- checks. Each check rolls this back, so the moved location is kept.
  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true,
      location = extensions.ST_GeogFromText('SRID=4326;POINT(0.0010 0.0010)')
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

-- New request for any bin, created p_age ago (as owner: the bin state is not checked).
CREATE OR REPLACE FUNCTION pg_temp.bg_request_for(p_bin uuid, p_age interval DEFAULT '0')
RETURNS uuid
LANGUAGE plpgsql
AS $f$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.pickup_requests (bin_id, created_by, created_at)
  VALUES (p_bin, '99999999-0000-4000-8000-000000000001', now() - p_age)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$f$;

-- Request and its offers as text, for example
-- 'pending_offer r2 waited | 1:R1:declined 2:R2:offered'.
CREATE OR REPLACE FUNCTION pg_temp.bg_state(p_request uuid)
RETURNS text
LANGUAGE sql
AS $f$
  SELECT r.status::text || ' r' || r.dispatch_round::text
    || CASE WHEN r.wait_started_at IS NULL THEN '' ELSE ' waited' END
    || ' | ' || pg_temp.bg_offers(r.id)
  FROM public.pickup_requests AS r
  WHERE r.id = p_request;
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
      AND abs(v_window - 60) < 1
      AND v_dist % 100 = 0;
    v_msg := format('offers=%s window_s=%s approx_m=%s', v_offers, round(v_window, 2), v_dist);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D01', 'rank-1 offer goes to the nearest recycler', '1:R1:offered, 60 s window, rounded distance', v_ok, v_msg);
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
      VALUES (v_req, '99999999-0000-4000-8000-000000000003', 2, clock_timestamp() + interval '60 seconds');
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
    PERFORM pg_temp.bg_age_offers(v_req, interval '55 seconds');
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
  PERFORM pg_temp.bg_report('D08', 'accepting 55 s after the offer still works', 'accepted', v_ok, v_msg);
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
    PERFORM pg_temp.bg_age_offers(v_req, interval '61 seconds');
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
  PERFORM pg_temp.bg_report('D09', 'accepting after 60 s fails and escalates', 'expired; 1:R1:expired 2:R2:offered', v_ok, v_msg);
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
    PERFORM pg_temp.bg_age_offers(v_req, interval '61 seconds');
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
    PERFORM pg_temp.bg_age_offers(v_req, interval '61 seconds');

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
-- 8. W: one offer per recycler, waiting queue, and waiting notice (0012, 0013)
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'pending_offer r1 | 1:R1:offered'
      AND v_sb = 'pending_offer r1 | 1:R2:offered';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W01', 'two requests at once go to two different recyclers', 'A to R1, B to R2', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'pending_offer r1 | 1:R1:offered'
      AND v_sb = 'pending_offer r1 waited | none';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W02', 'a request waits when the only eligible recycler has an offer', 'B waits without an offer', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    BEGIN
      INSERT INTO public.pickup_offers (request_id, recycler_id, rank, expires_at)
      VALUES (v_b, '99999999-0000-4000-8000-000000000002', 1, clock_timestamp() + interval '60 seconds');
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    v_ok := v_state = '23505';
    v_msg := format('second offer=%s', v_state);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W03', 'the unique index stops a second pending offer for one recycler', 'ERROR 23505 unique violation', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims(NULL);
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM public.process_expired_offers();
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'accepted r1 | 1:R1:accepted'
      AND v_sb = 'pending_offer r1 waited | none';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W04', 'a recycler with an accepted pickup receives no offers', 'B waits, also after a sweep', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 1));
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'expired r1 | 1:R1:declined'
      AND v_sb = 'pending_offer r1 waited | 1:R1:offered';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W05', 'declining gives the free recycler the waiting request', 'A expired (nobody else); B offered to R1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text; v_c uuid; v_sc text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    INSERT INTO public.bins (id, org_id, label, qr_code, location)
    VALUES ('22222222-2222-4222-8222-2222222222c3', '11111111-1111-4111-8111-111111111102', 'FAKE DATA - Bin C', 'FAKE-BIOGRID-BIN-C03',
      extensions.ST_GeogFromText('SRID=4326;POINT(0.0021 0.0021)'));
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202', interval '5 minutes');
    v_c := pg_temp.bg_request_for('22222222-2222-4222-8222-2222222222c3');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 1));
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_sc := pg_temp.bg_state(v_c);
    v_ok := v_sb = 'pending_offer r1 waited | none'
      AND v_sc = 'pending_offer r1 waited | 1:R1:offered';
    v_msg := format('B=[%s] C=[%s]', v_sb, v_sc);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W06', 'a recycler who becomes free gets the nearest waiting request', 'C (nearer, newer) before B (farther, older)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text; v_c uuid; v_sc text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    INSERT INTO public.bins (id, org_id, label, qr_code, location)
    VALUES ('22222222-2222-4222-8222-2222222222c3', '11111111-1111-4111-8111-111111111102', 'FAKE DATA - Bin C', 'FAKE-BIOGRID-BIN-C03',
      extensions.ST_GeogFromText('SRID=4326;POINT(0.0021 0.0021)'));
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims(NULL);
    v_c := pg_temp.bg_request_for('22222222-2222-4222-8222-2222222222c3', interval '1 minute');
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202', interval '5 minutes');
    -- R2 starts a shift right next to bin C.
    UPDATE public.profiles SET on_shift = true WHERE id = '99999999-0000-4000-8000-000000000003';
    INSERT INTO public.recycler_locations (user_id, location)
    VALUES ('99999999-0000-4000-8000-000000000003', extensions.ST_GeogFromText('SRID=4326;POINT(0.0021 0.0021)'));
    PERFORM public.process_expired_offers();
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_sc := pg_temp.bg_state(v_c);
    v_ok := v_sb = 'pending_offer r1 waited | 1:R2:offered'
      AND v_sc = 'pending_offer r1 waited | none';
    v_msg := format('B=[%s] C=[%s]', v_sb, v_sc);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W07', 'the sweep retries the oldest waiting request first', 'B (older) offered to R2; C still waits', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text; v_nine text; v_events integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims(NULL);
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    UPDATE public.pickup_requests SET wait_started_at = wait_started_at - interval '9 minutes' WHERE id = v_b;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    PERFORM public.process_expired_offers();
    RESET ROLE;
    v_nine := pg_temp.bg_state(v_b);
    UPDATE public.pickup_requests SET wait_started_at = wait_started_at - interval '2 minutes' WHERE id = v_b;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    PERFORM public.process_expired_offers();
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_b AND type = 'status_changed:expired' AND actor_id IS NULL;
    v_ok := v_nine = 'pending_offer r1 waited | none'
      AND v_sb = 'expired r1 waited | none' AND v_events = 1;
    v_msg := format('9 min=[%s] 11 min=[%s] system_events=%s', v_nine, v_sb, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W08', 'a request waits at most 10 minutes', 'still waiting at 9 min, expired at 11 min by the system', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text; v_n integer; v_other integer; v_after integer; v_row record; v_keys text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_n FROM public.get_my_waiting_notice();
    SELECT * INTO v_row FROM public.get_my_waiting_notice();
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_other FROM public.get_my_waiting_notice();
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_after FROM public.get_my_waiting_notice();
    RESET ROLE;
    SELECT string_agg(k, ',' ORDER BY k) INTO v_keys FROM jsonb_object_keys(to_jsonb(v_row)) AS k;
    v_ok := v_n = 1 AND v_other = 0 AND v_after = 0
      AND v_keys = 'approx_distance_m,zone_label' AND v_row.approx_distance_m % 100 = 0;
    v_msg := format('R1=%s R2=%s after_accept=%s columns=%s distance=%s', v_n, v_other, v_after, v_keys, v_row.approx_distance_m);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W09', 'the waiting notice shows only distance and zone, and only with an offer', '1 row with 2 safe columns; 0 without an offer or after accepting', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    UPDATE public.pickup_requests SET status = 'cancelled' WHERE id = v_a;
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'cancelled r1 | 1:R1:expired'
      AND v_sb = 'pending_offer r1 waited | 1:R1:offered';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W10', 'cancelling frees the recycler for the waiting request', 'A cancelled; B offered to R1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims(NULL);
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'collected r1 | 1:R1:accepted'
      AND v_sb = 'pending_offer r1 waited | 1:R1:offered';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('W11', 'collecting frees the recycler for the waiting request', 'A collected; B offered to R1', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 9. L: pickup deadline and release (0012)
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_deadline timestamptz; v_row record; v_left numeric;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    SELECT pickup_deadline INTO v_deadline FROM public.pickup_requests WHERE id = v_a;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT * INTO v_row FROM public.get_my_active_pickup();
    RESET ROLE;
    v_left := EXTRACT(EPOCH FROM (v_deadline - clock_timestamp()));
    v_ok := v_left BETWEEN 7140 AND 7200
      AND v_row.request_id = v_a AND v_row.pickup_deadline = v_deadline;
    v_msg := format('seconds_left=%s', round(v_left));
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L01', 'accepting starts a 2-hour deadline that the recycler can read', 'deadline in 2 h; id and deadline returned', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_state text; v_n integer; v_batches integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    UPDATE public.pickup_requests SET pickup_deadline = clock_timestamp() - interval '1 second' WHERE id = v_a;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    SELECT count(*) INTO v_n FROM public.get_my_active_pickup();
    RESET ROLE;
    SELECT count(*) INTO v_batches FROM public.batches WHERE request_id = v_a;
    v_ok := v_state = '55000' AND v_n = 0 AND v_batches = 0;
    v_msg := format('qr=%s active_rows=%s batches=%s', v_state, v_n, v_batches);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L02', 'after the deadline the QR is rejected and the location is hidden', 'ERROR 55000, 0 batches, 0 rows', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_sa text; v_second integer; v_state text; v_events integer; v_clean boolean;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    UPDATE public.pickup_requests SET pickup_deadline = clock_timestamp() - interval '1 second' WHERE id = v_a;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    PERFORM public.process_expired_offers();
    v_second := public.process_expired_offers();
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    SELECT accepted_by IS NULL AND accepted_at IS NULL AND pickup_deadline IS NULL INTO v_clean
    FROM public.pickup_requests WHERE id = v_a;
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_a AND type IN ('pickup_deadline_passed', 'status_changed:pending_offer') AND actor_id IS NULL;
    v_ok := v_sa = 'pending_offer r2 | 1:R1:expired 2:R2:offered'
      AND v_second = 0 AND v_state = 'P0002' AND v_clean AND v_events = 2;
    v_msg := format('A=[%s] second=%s qr=%s clean=%s system_events=%s', v_sa, v_second, v_state, v_clean, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L03', 'the sweep gives an overdue pickup to another recycler', 'round 2 offered to R2; second sweep 0; R1 QR P0002', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_sa text; v_other text; v_first text; v_again text; v_events integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    v_other := public.release_pickup(v_a);
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_first := public.release_pickup(v_a);
    v_again := public.release_pickup(v_a);
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_a AND type = 'pickup_released' AND actor_id = '99999999-0000-4000-8000-000000000002';
    v_ok := v_other = 'not_active' AND v_first = 'released' AND v_again = 'not_active'
      AND v_sa = 'pending_offer r2 | 1:R1:declined 2:R2:offered' AND v_events = 1;
    v_msg := format('R2=%s R1=%s again=%s A=[%s] events=%s', v_other, v_first, v_again, v_sa, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L04', 'only the recycler who accepted can release, and only once', 'R2 not_active; R1 released, then not_active; R2 offered', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_sa text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 2));
    PERFORM public.release_pickup(v_a);
    v_sa := pg_temp.bg_state(v_a);
    v_ok := v_sa = 'pending_offer r2 | 1:R1:declined 2:R2:declined 3:R1:offered';
    v_msg := format('A=[%s]', v_sa);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L05', 'a release restarts the search, but never with the same recycler', 'R1 (declined in round 1) is asked again; R2 (released) is not', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_sa text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_claims(NULL);
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM public.release_pickup(v_a);
    v_sa := pg_temp.bg_state(v_a);
    v_ok := v_sa = 'expired r2 | 1:R1:declined';
    v_msg := format('A=[%s]', v_sa);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L06', 'a released pickup expires when nobody else is eligible', 'expired in round 2', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_b uuid; v_sa text; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM public.release_pickup(v_a);
    PERFORM public.process_expired_offers();
    v_sa := pg_temp.bg_state(v_a);
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sa = 'pending_offer r2 waited | 1:R1:declined'
      AND v_sb = 'pending_offer r1 | 1:R2:offered';
    v_msg := format('A=[%s] B=[%s]', v_sa, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L07', 'a released pickup waits when the other recycler is busy', 'A waits in round 2, never back to R1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_state text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    BEGIN
      UPDATE public.pickup_requests SET pickup_deadline = NULL WHERE id = v_a;
      v_state := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_state := SQLSTATE;
    END;
    v_ok := v_state = '23514';
    v_msg := format('update=%s', v_state);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('L08', 'an accepted request cannot exist without a deadline', 'ERROR 23514 check violation', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 10. S: ending the shift (0012)
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_offer uuid; v_sa text; v_events integer; v_locations integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_a, 1);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000002';
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_offer AND type = 'offer_closed:shift_ended';
    SELECT count(*) INTO v_locations FROM public.recycler_locations WHERE user_id = '99999999-0000-4000-8000-000000000002';
    v_ok := v_sa = 'pending_offer r1 | 1:R1:declined 2:R2:offered'
      AND v_events = 1 AND v_locations = 0;
    v_msg := format('A=[%s] events=%s locations=%s', v_sa, v_events, v_locations);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S01', 'ending the shift declines the pending offer and moves it on', '1:R1:declined 2:R2:offered; location deleted', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_kept text; v_sa text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000002';
    RESET ROLE;
    v_kept := pg_temp.bg_state(v_a);
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_ok := v_kept = 'accepted r1 | 1:R1:accepted' AND v_sa = 'collected r1 | 1:R1:accepted';
    v_msg := format('kept=[%s] after QR=[%s]', v_kept, v_sa);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S02', 'an accepted pickup survives the shift and its QR still works', 'accepted after the shift; then collected', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_sa text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_age_offers(v_a, interval '61 seconds');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000002';
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_ok := v_sa = 'pending_offer r1 | 1:R1:expired 2:R2:offered';
    v_msg := format('A=[%s]', v_sa);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S03', 'an overdue offer is closed as expired when the shift ends', '1:R1:expired 2:R2:offered', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 11. Access and configuration of 0012 and 0013
-- ============================================================================

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_before integer; v_after integer; v_other integer;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_before FROM public.pickup_requests WHERE id = v_a;
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_after FROM public.pickup_requests WHERE id = v_a;
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_other FROM public.pickup_requests WHERE id = v_a;
    RESET ROLE;
    v_ok := v_before = 0 AND v_after = 1 AND v_other = 0;
    v_msg := format('offered=%s accepted=%s R2=%s', v_before, v_after, v_other);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('R12', 'recycler reads a request only after accepting it', '0 rows with an offer, 1 after accepting, 0 for R2', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_uid uuid; v_state text; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_uid IN ARRAY ARRAY['99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-0000000000ff']::uuid[] LOOP
      PERFORM pg_temp.bg_claims(v_uid);
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM public.release_pickup(gen_random_uuid());
        v_state := 'no error';
      EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE;
      END;
      v_states := v_states || v_state;
      BEGIN
        PERFORM * FROM public.get_my_waiting_notice();
        v_state := 'no error';
      EXCEPTION WHEN OTHERS THEN
        v_state := SQLSTATE;
      END;
      v_states := v_states || v_state;
      RESET ROLE;
    END LOOP;
    v_ok := v_states = ARRAY['42501', '42501', '42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G07', 'only recyclers can call release_pickup and get_my_waiting_notice', 'ERROR 42501 four times (kitchen, user without a profile)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_open text;
BEGIN
  BEGIN
    SELECT string_agg(x.role_name || ' ' || x.object, ', ')
    INTO v_open
    FROM (
      SELECT u.role_name, f.object
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY[
        'public.eligible_recyclers(uuid)',
        'public.recycler_is_busy(uuid)',
        'public.try_offer_to_recycler(uuid, uuid, double precision)',
        'public.dispatch_next_offer(uuid)',
        'public.dispatch_to_recycler(uuid)',
        'public.reopen_accepted_request(uuid, public.offer_status, text, uuid)'
      ]) AS f (object)
      WHERE has_function_privilege(u.role_name, f.object, 'EXECUTE')
      UNION ALL
      SELECT u.role_name, c.object || ' ' || p.privilege
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY['dispatch_round', 'wait_started_at', 'pickup_deadline']) AS c (object)
      CROSS JOIN unnest(ARRAY['INSERT', 'UPDATE']) AS p (privilege)
      WHERE has_column_privilege(u.role_name, 'public.pickup_requests', c.object, p.privilege)
    ) AS x;
    v_ok := v_open IS NULL;
    v_msg := 'open: ' || COALESCE(v_open, 'none');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G08', 'clients cannot call internal functions or write the new columns', 'no privilege for anon or authenticated', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
BEGIN
  BEGIN
    v_ok := public.pickup_window() = interval '2 hours'
      AND public.max_recycler_wait() = interval '10 minutes';
    v_msg := format('pickup=%s wait=%s', public.pickup_window(), public.max_recycler_wait());
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D18', 'configured limits', 'pickup 2 h, wait 10 min', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 12. S: shift lifecycle (0014)
-- ============================================================================

-- Sets the claims of one login session.
CREATE OR REPLACE FUNCTION pg_temp.bg_session(p_uid uuid, p_session text)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  PERFORM set_config(
    'request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated', 'session_id', p_session)::text,
    true
  );
  PERFORM set_config('request.jwt.claim.sub', p_uid::text, true);
END;
$f$;

-- A shift turned on p_started ago whose last location is p_located old; NULL
-- means it never sent one. Call as the owner.
CREATE OR REPLACE FUNCTION pg_temp.bg_age_shift(
  p_uid uuid, p_started interval, p_located interval DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  -- on_shift is not in the SET list, so the stamp trigger does not run.
  UPDATE public.profiles SET shift_started_at = now() - p_started WHERE id = p_uid;
  IF p_located IS NULL THEN
    DELETE FROM public.recycler_locations WHERE user_id = p_uid;
  ELSE
    ALTER TABLE public.recycler_locations DISABLE TRIGGER trg_recycler_locations_stamp;
    UPDATE public.recycler_locations SET updated_at = now() - p_located WHERE user_id = p_uid;
    ALTER TABLE public.recycler_locations ENABLE TRIGGER trg_recycler_locations_stamp;
  END IF;
END;
$f$;

-- What the app sends: an upsert of its own location. Returns the SQLSTATE.
-- Call while acting as `authenticated`.
CREATE OR REPLACE FUNCTION pg_temp.bg_send_location(p_uid uuid)
RETURNS text
LANGUAGE plpgsql
AS $f$
BEGIN
  INSERT INTO public.recycler_locations (user_id, location)
  VALUES (p_uid, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'))
  ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;
  RETURN 'ok';
EXCEPTION WHEN OTHERS THEN
  RETURN SQLSTATE;
END;
$f$;

CREATE OR REPLACE FUNCTION pg_temp.bg_shift(p_uid uuid)
RETURNS text
LANGUAGE sql
AS $f$
  SELECT CASE WHEN p.on_shift THEN 'on' ELSE 'off' END
    || ' ' || COALESCE(p.shift_session_id, '-')
    || CASE WHEN p.shift_started_at IS NULL THEN '' ELSE ' started' END
  FROM public.profiles AS p
  WHERE p.id = p_uid;
$f$;

GRANT EXECUTE ON FUNCTION pg_temp.bg_send_location(uuid) TO authenticated;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_on text; v_off text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_session(c_r1, 'session-a');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    RESET ROLE;
    v_on := pg_temp.bg_shift(c_r1);
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    RESET ROLE;
    v_off := pg_temp.bg_shift(c_r1);
    v_ok := v_on = 'on session-a started' AND v_off = 'off -';
    v_msg := format('on=[%s] off=[%s]', v_on, v_off);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S04', 'the server records when a shift starts and from which session', 'stamped on, cleared off', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_sa text; v_shift text;
  v_a uuid; v_offer uuid; v_locations integer; v_events integer;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_kitchen constant uuid := '99999999-0000-4000-8000-000000000001';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_a, 1);
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
    PERFORM pg_temp.bg_claims(c_kitchen);
    SET LOCAL ROLE authenticated;
    PERFORM public.process_expired_offers();
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_shift := pg_temp.bg_shift(c_r1);
    SELECT count(*) INTO v_locations FROM public.recycler_locations WHERE user_id = c_r1;
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_offer AND type = 'offer_closed:shift_ended' AND actor_id IS NULL;
    v_ok := v_sa = 'pending_offer r1 | 1:R1:declined 2:R2:offered'
      AND v_shift = 'off -' AND v_locations = 0 AND v_events = 1;
    v_msg := format('A=[%s] R1=[%s] locations=%s events=%s', v_sa, v_shift, v_locations, v_events);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S05', 'the sweep ends a shift silent for 11 min and moves its offer on', 'off; 1:R1:declined 2:R2:offered; no actor', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
  v_recent text; v_never_new text; v_never_old text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_age_shift(c_r1, interval '30 minutes', interval '9 minutes');
    PERFORM pg_temp.bg_age_shift(c_r2, interval '9 minutes');
    PERFORM public.process_expired_offers();
    v_recent := split_part(pg_temp.bg_shift(c_r1), ' ', 1);
    v_never_new := split_part(pg_temp.bg_shift(c_r2), ' ', 1);
    PERFORM pg_temp.bg_age_shift(c_r2, interval '11 minutes');
    PERFORM public.process_expired_offers();
    v_never_old := split_part(pg_temp.bg_shift(c_r2), ' ', 1);
    v_ok := v_recent = 'on' AND v_never_new = 'on' AND v_never_old = 'off';
    v_msg := format('9 min location=%s never sent: 9 min=%s 11 min=%s', v_recent, v_never_new, v_never_old);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S06', 'recent shifts are kept; one that never reported ends after 10 min', 'on, on, off', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_kept text; v_shift text; v_sa text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
    PERFORM public.process_expired_offers();
    v_kept := pg_temp.bg_state(v_a);
    v_shift := pg_temp.bg_shift(c_r1);
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    v_ok := v_kept = 'accepted r1 | 1:R1:accepted' AND v_shift = 'off -'
      AND v_sa = 'collected r1 | 1:R1:accepted';
    v_msg := format('kept=[%s] R1=[%s] after QR=[%s]', v_kept, v_shift, v_sa);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S07', 'an accepted pickup survives a shift the server ends', 'kept, then collected by QR', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_recent text; v_stale text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '9 minutes');
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    v_recent := pg_temp.bg_send_location(c_r1);
    RESET ROLE;
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    v_stale := pg_temp.bg_send_location(c_r1);
    RESET ROLE;
    v_ok := v_recent = 'ok' AND v_stale = '42501';
    v_msg := format('9 min=%s 11 min=%s', v_recent, v_stale);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S08', 'a stale shift cannot be revived by sending a location', 'ok, then ERROR 42501', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_states text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_session(c_r1, 'session-a');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    v_states := v_states || public.sync_shift();
    RESET ROLE;
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
    PERFORM pg_temp.bg_session(c_r1, 'session-a');
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.sync_shift();
    v_states := v_states || public.sync_shift();
    RESET ROLE;
    v_states := v_states || pg_temp.bg_shift(c_r1);
    v_ok := v_states = ARRAY['on', 'closed_stale', 'off', 'off -'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S09', 'sync_shift keeps a live shift and ends a stale one without a sweep', 'on, closed_stale, off', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_states text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_session(c_r1, 'session-a');
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    RESET ROLE;
    PERFORM pg_temp.bg_session(c_r1, 'session-b');
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.sync_shift();
    v_states := v_states || pg_temp.bg_send_location(c_r1);
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    v_states := v_states || public.sync_shift();
    v_states := v_states || pg_temp.bg_send_location(c_r1);
    RESET ROLE;
    PERFORM pg_temp.bg_session(c_r1, 'session-a');
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.sync_shift();
    v_states := v_states || pg_temp.bg_send_location(c_r1);
    RESET ROLE;
    v_ok := v_states = ARRAY['other_device', '42501', 'on', 'ok', 'other_device', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S10', 'a shift belongs to one session until another turns it on', 'B: other_device, 42501, on, ok; A: other_device, 42501', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_states text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    PERFORM pg_temp.bg_age_shift(c_r1, interval '1 minute', interval '1 minute');
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.sync_shift(true);
    RESET ROLE;
    PERFORM pg_temp.bg_age_shift(c_r1, interval '1 minute');
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.sync_shift();
    v_states := v_states || public.sync_shift(true);
    RESET ROLE;
    v_states := v_states || pg_temp.bg_shift(c_r1);
    v_ok := v_states = ARRAY['on', 'on', 'closed_stale', 'off -'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('S11', 'reopening the app ends a shift that never sent a location', 'on, on, closed_stale', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_uid uuid; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_uid IN ARRAY ARRAY['99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-0000000000ff']::uuid[] LOOP
      PERFORM pg_temp.bg_claims(v_uid);
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM public.sync_shift();
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    v_ok := v_states = ARRAY['42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G09', 'only recyclers can call sync_shift', 'ERROR 42501 twice (kitchen, user without a profile)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_open text;
BEGIN
  BEGIN
    SELECT string_agg(x.role_name || ' ' || x.object, ', ')
    INTO v_open
    FROM (
      SELECT u.role_name, f.object
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY[
        'public.current_session_id()',
        'public.shift_is_stale(uuid)',
        'public.close_stale_shift(uuid)',
        'public.close_stale_shifts()'
      ]) AS f (object)
      WHERE has_function_privilege(u.role_name, f.object, 'EXECUTE')
      UNION ALL
      SELECT u.role_name, c.object || ' ' || p.privilege
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY['shift_started_at', 'shift_session_id']) AS c (object)
      CROSS JOIN unnest(ARRAY['INSERT', 'UPDATE']) AS p (privilege)
      WHERE has_column_privilege(u.role_name, 'public.profiles', c.object, p.privilege)
      UNION ALL
      SELECT 'anon', 'public.sync_shift(boolean)'
      WHERE has_function_privilege('anon', 'public.sync_shift(boolean)', 'EXECUTE')
    ) AS x;
    v_ok := v_open IS NULL;
    v_msg := 'open: ' || COALESCE(v_open, 'none');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G10', 'clients cannot call the 0014 helpers or write its columns', 'no privilege for anon or authenticated', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
BEGIN
  BEGIN
    v_ok := public.shift_timeout() = interval '10 minutes';
    v_msg := format('timeout=%s', public.shift_timeout());
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('D19', 'configured shift timeout', '10 min', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 13. T: location reports with a shift token (0015)
-- ============================================================================

-- Fixture plus a login session with its shift on. Returns a report token.
CREATE OR REPLACE FUNCTION pg_temp.bg_token(p_uid uuid, p_session uuid)
RETURNS text
LANGUAGE plpgsql
AS $f$
DECLARE
  v_token text;
BEGIN
  INSERT INTO auth.sessions (id, user_id) VALUES (p_session, p_uid) ON CONFLICT DO NOTHING;
  PERFORM pg_temp.bg_session(p_uid, p_session::text);
  SET LOCAL ROLE authenticated;
  UPDATE public.profiles SET on_shift = true WHERE id = p_uid;
  v_token := public.issue_report_token();
  RESET ROLE;
  RETURN v_token;
END;
$f$;

-- What the Android app sends: no login session, only the token.
CREATE OR REPLACE FUNCTION pg_temp.bg_report_location(
  p_token text, p_lat double precision DEFAULT NULL, p_lng double precision DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
AS $f$
DECLARE
  v_answer text;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  SET LOCAL ROLE anon;
  v_answer := public.report_location(p_token, p_lat, p_lng);
  RESET ROLE;
  RETURN v_answer;
END;
$f$;

-- FAKE location of a user as 'lat lng', or 'none'.
CREATE OR REPLACE FUNCTION pg_temp.bg_where(p_uid uuid)
RETURNS text
LANGUAGE sql
AS $f$
  SELECT COALESCE((
    SELECT extensions.ST_Y(rl.location::extensions.geometry)::text
      || ' ' || extensions.ST_X(rl.location::extensions.geometry)::text
    FROM public.recycler_locations AS rl
    WHERE rl.user_id = p_uid
  ), 'none');
$f$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_token text; v_hashed boolean; v_leak integer;
  v_other text; v_no_session text; v_off text; v_stale text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_sa constant uuid := '99999999-0000-4000-8000-0000000000a1';
  c_sb constant uuid := '99999999-0000-4000-8000-0000000000b1';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_token := pg_temp.bg_token(c_r1, c_sa);
    SELECT t.token_hash = sha256(convert_to(v_token, 'UTF8')) INTO v_hashed
    FROM public.shift_report_tokens AS t WHERE t.user_id = c_r1;
    SELECT count(*) INTO v_leak FROM public.shift_report_tokens AS t
    WHERE strpos(t::text, v_token) > 0;

    INSERT INTO auth.sessions (id, user_id) VALUES (c_sb, c_r1);
    PERFORM pg_temp.bg_session(c_r1, c_sb::text);
    SET LOCAL ROLE authenticated;
    v_other := COALESCE(public.issue_report_token(), 'null');
    RESET ROLE;
    PERFORM pg_temp.bg_claims(c_r1);
    SET LOCAL ROLE authenticated;
    v_no_session := COALESCE(public.issue_report_token(), 'null');
    RESET ROLE;
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
    PERFORM pg_temp.bg_session(c_r1, c_sa::text);
    SET LOCAL ROLE authenticated;
    v_stale := COALESCE(public.issue_report_token(), 'null');
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    v_off := COALESCE(public.issue_report_token(), 'null');
    RESET ROLE;

    v_ok := v_token ~ '^[0-9a-f]{64}$' AND v_hashed AND v_leak = 0
      AND v_other = 'null' AND v_no_session = 'null' AND v_stale = 'null' AND v_off = 'null';
    -- Never print a token, not even one that is rolled back.
    v_msg := format('issued=%s hashed=%s stored as is=%s refused: other session=%s no session=%s stale=%s off=%s',
      v_token IS NOT NULL, v_hashed, v_leak,
      v_other = 'null', v_no_session = 'null', v_stale = 'null', v_off = 'null');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T01', 'a token is issued only to the session with the active shift, and only its hash is stored', 'issued and hashed; refused four times', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_token text; v_answers text[] := ARRAY[]::text[];
  v_r1 text; v_r2 text; v_fresh boolean;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_token := pg_temp.bg_token(c_r1, '99999999-0000-4000-8000-0000000000a1');
    PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '9 minutes');
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0.003, 0.002);
    v_r1 := pg_temp.bg_where(c_r1);
    v_r2 := pg_temp.bg_where(c_r2);
    SELECT rl.updated_at = now() INTO v_fresh
    FROM public.recycler_locations AS rl WHERE rl.user_id = c_r1;
    v_ok := v_answers = ARRAY['ok'] AND v_r1 = '0.003 0.002' AND v_r2 = '0.004 0.004' AND v_fresh;
    v_msg := format('answer=%s R1=[%s] R2=[%s] stamped=%s', v_answers, v_r1, v_r2, v_fresh);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T02', 'report_location stores the location of the token''s owner only', 'ok; R1 moved (FAKE), R2 untouched', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_t1 text; v_t2 text; v_answers text[] := ARRAY[]::text[];
  v_r1 text; v_r2 text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_t1 := pg_temp.bg_token(c_r1, '99999999-0000-4000-8000-0000000000a1');
    v_t2 := pg_temp.bg_token(c_r2, '99999999-0000-4000-8000-0000000000a2');
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    -- R1's token gives nothing while R2 is on shift, and R2's still works.
    v_answers := v_answers || pg_temp.bg_report_location(v_t1, 0.003, 0.002);
    v_r1 := pg_temp.bg_where(c_r1);
    v_r2 := pg_temp.bg_where(c_r2);
    v_answers := v_answers || pg_temp.bg_report_location(v_t2, 0.003, 0.002);
    v_ok := v_t1 <> v_t2 AND v_answers = ARRAY['ended', 'ok']
      AND v_r1 = 'none' AND v_r2 = '0.004 0.004' AND pg_temp.bg_where(c_r2) = '0.003 0.002';
    v_msg := format('answers=%s after R1''s token: R1=[%s] R2=[%s]', v_answers, v_r1, v_r2);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T03', 'a token never serves another recycler', 'R1''s ended, R2''s ok; R2 untouched by R1''s', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_case text; v_token text;
  v_before text; v_after text; v_results text[] := ARRAY[]::text[]; v_locations integer := 0; v_n integer;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_sa constant uuid := '99999999-0000-4000-8000-0000000000a1';
  c_sb constant uuid := '99999999-0000-4000-8000-0000000000b1';
BEGIN
  BEGIN
    INSERT INTO auth.sessions (id, user_id) VALUES (c_sb, c_r1);
    FOREACH v_case IN ARRAY ARRAY[
      'turned off', 'off and on again', 'swept as stale', 'stale, not swept yet',
      'on in another session', 'signed out', 'session expired'
    ] LOOP
      PERFORM pg_temp.bg_fixture();
      v_token := pg_temp.bg_token(c_r1, c_sa);
      v_before := pg_temp.bg_report_location(v_token);
      PERFORM pg_temp.bg_session(c_r1, c_sa::text);
      CASE v_case
        WHEN 'turned off' THEN
          UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
        WHEN 'off and on again' THEN
          UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
          UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
        WHEN 'swept as stale' THEN
          PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
          PERFORM public.process_expired_offers();
        WHEN 'stale, not swept yet' THEN
          PERFORM pg_temp.bg_age_shift(c_r1, interval '20 minutes', interval '11 minutes');
        WHEN 'on in another session' THEN
          PERFORM pg_temp.bg_session(c_r1, c_sb::text);
          UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
        WHEN 'signed out' THEN
          DELETE FROM auth.sessions WHERE id = c_sa;
        WHEN 'session expired' THEN
          UPDATE auth.sessions SET not_after = now() - interval '1 minute' WHERE id = c_sa;
      END CASE;
      DELETE FROM public.recycler_locations WHERE user_id = c_r1 AND v_case <> 'stale, not swept yet';
      v_after := pg_temp.bg_report_location(v_token, 0.003, 0.002);
      SELECT count(*) INTO v_n FROM public.recycler_locations AS rl
      WHERE rl.user_id = c_r1 AND rl.updated_at = now();
      v_locations := v_locations + v_n;
      v_results := v_results || format('%s: %s>%s', v_case, v_before, v_after);
      UPDATE auth.sessions SET not_after = NULL WHERE id = c_sa;
    END LOOP;
    v_ok := v_locations = 0 AND cardinality(v_results) = 7
      AND NOT EXISTS (SELECT 1 FROM unnest(v_results) AS r (line) WHERE r.line NOT LIKE '%: ok>ended');
    v_msg := format('%s; locations stored=%s', array_to_string(v_results, ', '), v_locations);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T04', 'a token does not outlive its shift or its login session', 'ok>ended seven times, nothing stored', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_first text; v_second text; v_rows integer;
  v_answers text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_sa constant uuid := '99999999-0000-4000-8000-0000000000a1';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_first := pg_temp.bg_token(c_r1, c_sa);
    v_answers := v_answers || pg_temp.bg_report_location(v_first, 0.003, 0.002);
    PERFORM pg_temp.bg_session(c_r1, c_sa::text);
    SET LOCAL ROLE authenticated;
    v_second := public.issue_report_token();
    RESET ROLE;
    v_answers := v_answers || pg_temp.bg_report_location(v_first);
    -- The new token does not reset the frequency limit.
    v_answers := v_answers || pg_temp.bg_report_location(v_second, 0.003, 0.002);
    SELECT count(*) INTO v_rows FROM public.shift_report_tokens WHERE user_id = c_r1;
    v_ok := v_answers = ARRAY['ok', 'ended', 'too_soon'] AND v_rows = 1;
    v_msg := format('answers=%s rows=%s', v_answers, v_rows);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T05', 'one token per recycler: a new one replaces the earlier one', 'ok, ended, too_soon; 1 row', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_token text; v_answers text[] := ARRAY[]::text[];
  v_where text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_token := pg_temp.bg_token(c_r1, '99999999-0000-4000-8000-0000000000a1');
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 90.1, 0);
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0, -180.1);
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 'NaN', 0);
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0, 'Infinity');
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0, NULL);
    v_answers := v_answers || pg_temp.bg_report_location(v_token);
    v_where := pg_temp.bg_where(c_r1);
    v_ok := v_answers = ARRAY['invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'ok']
      AND v_where = '0.002 0.002';
    v_msg := format('answers=%s R1=[%s]', v_answers, v_where);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T06', 'coordinates out of range are not stored; without any, it only answers', 'invalid five times, ok; location unchanged', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_token text; v_answers text[] := ARRAY[]::text[];
  v_kept text; v_moved text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_token := pg_temp.bg_token(c_r1, '99999999-0000-4000-8000-0000000000a1');
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0.003, 0.002);
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0.005, 0.005);
    v_kept := pg_temp.bg_where(c_r1);
    UPDATE public.shift_report_tokens
    SET last_reported_at = last_reported_at - public.min_report_interval()
    WHERE user_id = c_r1;
    v_answers := v_answers || pg_temp.bg_report_location(v_token, 0.005, 0.005);
    v_moved := pg_temp.bg_where(c_r1);
    v_ok := v_answers = ARRAY['ok', 'too_soon', 'ok'] AND v_kept = '0.003 0.002'
      AND v_moved = '0.005 0.005' AND public.min_report_interval() = interval '10 seconds';
    v_msg := format('answers=%s kept=[%s] moved=[%s]', v_answers, v_kept, v_moved);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T07', 'at most one location is stored every 10 seconds', 'ok, too_soon, ok', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_answers text[] := ARRAY[]::text[]; v_token text; v_guess text;
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    v_token := pg_temp.bg_token(c_r1, '99999999-0000-4000-8000-0000000000a1');
    FOREACH v_guess IN ARRAY ARRAY[
      NULL, '', repeat('0', 64), upper(v_token) || ' ', c_r1::text,
      encode(sha256(convert_to(v_token, 'UTF8')), 'hex')
    ] LOOP
      v_answers := v_answers || pg_temp.bg_report_location(v_guess, 0.003, 0.002);
    END LOOP;
    v_ok := v_answers = array_fill('ended'::text, ARRAY[6]) AND pg_temp.bg_where(c_r1) = '0.002 0.002';
    v_msg := format('answers=%s', v_answers);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('T08', 'a missing, wrong, or already hashed token gives nothing away', 'ended six times, without an error', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_uid uuid; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_uid IN ARRAY ARRAY['99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-0000000000ff']::uuid[] LOOP
      PERFORM pg_temp.bg_session(v_uid, 'session-a');
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM public.issue_report_token();
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    v_ok := v_states = ARRAY['42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G11', 'only recyclers can ask for a report token', 'ERROR 42501 twice (kitchen, user without a profile)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_anon text; v_open text;
BEGIN
  BEGIN
    -- Everything anon can call, read, or write in public.
    SELECT string_agg(x.object, ', ')
    INTO v_anon
    FROM (
      SELECT f.proname::text AS object
      FROM pg_catalog.pg_proc AS f
      WHERE f.pronamespace = 'public'::regnamespace
        AND f.prorettype NOT IN ('trigger'::regtype, 'event_trigger'::regtype)
        AND has_function_privilege('anon', f.oid, 'EXECUTE')
      UNION ALL
      SELECT c.relname::text
      FROM pg_catalog.pg_class AS c
      WHERE c.relnamespace = 'public'::regnamespace
        AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
        AND (
          has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')
          OR has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE')
        )
    ) AS x;
    SELECT string_agg(x.object, ', ')
    INTO v_open
    FROM (
      SELECT f.object
      FROM unnest(ARRAY[
        'public.report_location(text, double precision, double precision)',
        'public.shift_session_is_live(uuid, text)',
        'public.min_report_interval()'
      ]) AS f (object)
      WHERE has_function_privilege('authenticated', f.object, 'EXECUTE')
      UNION ALL
      SELECT 'shift_report_tokens'
      WHERE has_table_privilege('authenticated', 'public.shift_report_tokens', 'SELECT, INSERT, UPDATE, DELETE')
        OR has_any_column_privilege('authenticated', 'public.shift_report_tokens', 'SELECT, INSERT, UPDATE')
    ) AS x;
    v_ok := v_anon = 'report_location' AND v_open IS NULL;
    v_msg := format('anon: %s; signed-in users: %s', COALESCE(v_anon, 'none'), COALESCE(v_open, 'none'));
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G12', 'anon reaches report_location and nothing else; nobody reads the tokens', 'anon: report_location; signed-in users: none', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 14. N: push notifications of offers (0016)
--     Nothing is really sent: pg_net waits for a commit, and every check rolls
--     back. Device ids, address, and secret are FAKE.
-- ============================================================================

-- Fixture plus one phone for a session of R1 that holds the shift, and the Vault
-- secrets (any real ones are replaced only inside the check).
CREATE OR REPLACE FUNCTION pg_temp.bg_push_fixture(p_secrets boolean DEFAULT true)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  PERFORM pg_temp.bg_fixture();
  PERFORM pg_temp.bg_token('99999999-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001');
  PERFORM pg_temp.bg_register('99999999-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'FAKE-phone-1');
  PERFORM pg_temp.bg_claims(NULL);
  DELETE FROM vault.secrets WHERE name IN ('offer_push_url', 'offer_push_secret');
  IF p_secrets THEN
    PERFORM vault.create_secret('https://push.example.invalid/offer-push', 'offer_push_url');
    PERFORM vault.create_secret('FAKE-shared-secret', 'offer_push_secret');
  END IF;
END;
$f$;

-- What the app sends after the phone registered with Firebase.
CREATE OR REPLACE FUNCTION pg_temp.bg_register(p_uid uuid, p_session uuid, p_device text)
RETURNS boolean
LANGUAGE plpgsql
AS $f$
DECLARE
  v_ok boolean;
BEGIN
  INSERT INTO auth.sessions (id, user_id) VALUES (p_session, p_uid) ON CONFLICT DO NOTHING;
  PERFORM pg_temp.bg_session(p_uid, p_session::text);
  SET LOCAL ROLE authenticated;
  v_ok := public.register_push_device(p_device);
  RESET ROLE;
  RETURN v_ok;
END;
$f$;

-- Requests queued for one offer.
CREATE OR REPLACE FUNCTION pg_temp.bg_queued(p_offer uuid)
RETURNS bigint
LANGUAGE sql
AS $f$
  SELECT count(*) FROM net.http_request_queue AS q
  WHERE q.url = 'https://push.example.invalid/offer-push'
    AND convert_from(q.body, 'UTF8')::jsonb ->> 'offer_id' = p_offer::text;
$f$;

-- Who would be told about an offer, as 'device:open' or 'device:closed'.
CREATE OR REPLACE FUNCTION pg_temp.bg_targets(p_offer uuid)
RETURNS text
LANGUAGE plpgsql
AS $f$
DECLARE
  v_text text;
BEGIN
  SET LOCAL ROLE service_role;
  SELECT COALESCE(string_agg(
    t.installation_id || CASE WHEN t.seconds_left > 0 THEN ':open' ELSE ':closed' END,
    ' ' ORDER BY t.installation_id), 'none')
  INTO v_text
  FROM public.offer_push_targets(p_offer) AS t;
  RESET ROLE;
  RETURN v_text;
END;
$f$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_n bigint; v_n2 bigint; v_body jsonb; v_headers jsonb;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_push_fixture();
    v_req := pg_temp.bg_new_request();
    v_n := pg_temp.bg_queued(pg_temp.bg_offer(v_req, 1));
    SELECT convert_from(q.body, 'UTF8')::jsonb, q.headers INTO v_body, v_headers
    FROM net.http_request_queue AS q
    WHERE q.url = 'https://push.example.invalid/offer-push';
    -- R2 has no phone.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_req, 1));
    v_n2 := pg_temp.bg_queued(pg_temp.bg_offer(v_req, 2));
    v_ok := v_n = 1 AND v_n2 = 0
      AND v_body = jsonb_build_object('offer_id', pg_temp.bg_offer(v_req, 1))
      AND v_headers ->> 'x-push-secret' = 'FAKE-shared-secret';
    v_msg := format('R1=%s R2=%s keys=%s', v_n, v_n2, (SELECT string_agg(k, ',') FROM jsonb_object_keys(v_body) AS k));
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N01', 'a new offer queues one request with only its id, and only for a recycler with a phone', 'R1=1 R2=0 keys=offer_id', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_way text; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_way IN ARRAY ARRAY['accept', 'decline', 'cancel', 'shift', 'overdue'] LOOP
      PERFORM pg_temp.bg_push_fixture();
      v_req := pg_temp.bg_new_request();
      v_offer := pg_temp.bg_offer(v_req, 1);
      PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
      CASE v_way
        WHEN 'accept' THEN PERFORM public.accept_offer(v_offer);
        WHEN 'decline' THEN PERFORM public.decline_offer(v_offer);
        WHEN 'cancel' THEN UPDATE public.pickup_requests SET status = 'cancelled' WHERE id = v_req;
        WHEN 'shift' THEN UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000002';
        WHEN 'overdue' THEN
          PERFORM pg_temp.bg_age_offers(v_req, interval '61 seconds');
          PERFORM public.process_expired_offers();
      END CASE;
      v_states := v_states || format('%s=%s %s', v_way, pg_temp.bg_queued(v_offer), pg_temp.bg_targets(v_offer));
    END LOOP;
    v_ok := v_states = ARRAY[
      'accept=2 FAKE-phone-1:closed', 'decline=2 FAKE-phone-1:closed', 'cancel=2 FAKE-phone-1:closed',
      'shift=2 FAKE-phone-1:closed', 'overdue=1 FAKE-phone-1:closed'
    ];
    v_msg := array_to_string(v_states, '; ');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N02', 'an offer closed before its deadline queues a second request; an overdue one does not', 'two requests four times, then one; always closed', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_states text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_push_fixture();
    -- Another ID for the same session, then the same phone for R2.
    v_states := v_states || pg_temp.bg_register(c_r1, 'aaaaaaaa-0000-4000-8000-000000000001', 'FAKE-phone-1b')::text;
    v_states := v_states || (SELECT string_agg(installation_id, ' ') FROM public.push_devices WHERE user_id = c_r1);
    v_states := v_states || pg_temp.bg_register(c_r2, 'bbbbbbbb-0000-4000-8000-000000000002', 'FAKE-phone-1b')::text;
    v_states := v_states || (SELECT count(*)::text FROM public.push_devices WHERE user_id = c_r1);
    v_states := v_states || (SELECT string_agg(installation_id, ' ') FROM public.push_devices WHERE user_id = c_r2);
    -- Refused: not an ID, missing, and someone else's session.
    v_states := v_states || pg_temp.bg_register(c_r1, 'aaaaaaaa-0000-4000-8000-000000000001', 'not an id')::text;
    v_states := v_states || pg_temp.bg_register(c_r1, 'aaaaaaaa-0000-4000-8000-000000000001', NULL)::text;
    v_states := v_states || pg_temp.bg_register(c_r1, 'bbbbbbbb-0000-4000-8000-000000000002', 'FAKE-phone-3')::text;
    v_ok := v_states = ARRAY['true', 'FAKE-phone-1b', 'true', '0', 'FAKE-phone-1b', 'false', 'false', 'false'];
    v_msg := array_to_string(v_states, ', ');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N03', 'a phone has one owner and a session one phone', 'replaced, then moved to R2; refused three times', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_before bigint; v_after bigint;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_push_fixture();
    PERFORM pg_temp.bg_register('99999999-0000-4000-8000-000000000002', 'cccccccc-0000-4000-8000-000000000003', 'FAKE-phone-2');
    SELECT count(*) INTO v_before FROM public.push_devices WHERE installation_id LIKE 'FAKE-%';
    -- What Supabase Auth does when signing out.
    DELETE FROM auth.sessions WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001';
    SELECT count(*) INTO v_after FROM public.push_devices WHERE installation_id LIKE 'FAKE-%';
    v_ok := v_before = 2 AND v_after = 1
      AND EXISTS (SELECT 1 FROM public.push_devices WHERE installation_id = 'FAKE-phone-2');
    v_msg := format('phones=%s, then %s', v_before, v_after);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N04', 'signing out deletes the phone of that session only', 'phones=2, then 1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_offer uuid; v_states text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_push_fixture();
    PERFORM pg_temp.bg_register(c_r1, 'cccccccc-0000-4000-8000-000000000003', 'FAKE-phone-2');
    PERFORM pg_temp.bg_claims(NULL);
    v_req := pg_temp.bg_new_request();
    v_offer := pg_temp.bg_offer(v_req, 1);
    v_states := v_states || pg_temp.bg_targets(v_offer);
    UPDATE auth.sessions SET not_after = now() - interval '1 second' WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001';
    v_states := v_states || pg_temp.bg_targets(v_offer);
    UPDATE auth.sessions SET not_after = NULL WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001';
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(v_offer);
    v_states := v_states || pg_temp.bg_targets(v_offer);
    v_states := v_states || pg_temp.bg_targets(gen_random_uuid());
    v_ok := v_states = ARRAY['FAKE-phone-1:open', 'none', 'FAKE-phone-1:closed FAKE-phone-2:closed', 'none'];
    v_msg := array_to_string(v_states, '; ');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N05', 'an offer rings only on the phone that holds the shift; its end reaches every phone', 'phone 1 open; none when its session expired; both closed; none for an unknown offer', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_left text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_push_fixture();
    PERFORM pg_temp.bg_register('99999999-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000002', 'FAKE-phone-2');
    SET LOCAL ROLE service_role;
    PERFORM public.forget_push_device('FAKE-phone-1');
    RESET ROLE;
    SELECT string_agg(installation_id, ' ') INTO v_left FROM public.push_devices WHERE installation_id LIKE 'FAKE-%';
    v_ok := v_left = 'FAKE-phone-2';
    v_msg := format('left: %s', v_left);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N06', 'a phone that FCM rejects is deleted, and only that one', 'left: FAKE-phone-2', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_req uuid; v_case text; v_url text; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_case IN ARRAY ARRAY['no secrets', 'not https', 'queue fails'] LOOP
      PERFORM pg_temp.bg_push_fixture(false);
      IF v_case = 'not https' THEN
        PERFORM vault.create_secret('http://push.example.invalid/offer-push', 'offer_push_url');
        PERFORM vault.create_secret('FAKE-shared-secret', 'offer_push_secret');
      ELSIF v_case = 'queue fails' THEN
        -- pg_net raises an error for an address without a host.
        PERFORM vault.create_secret('https://', 'offer_push_url');
        PERFORM vault.create_secret('FAKE-shared-secret', 'offer_push_secret');
      END IF;
      v_req := pg_temp.bg_new_request();
      v_states := v_states || format('%s: %s queued=%s', v_case, pg_temp.bg_offers(v_req),
        (SELECT count(*) FROM net.http_request_queue AS q
          WHERE convert_from(q.body, 'UTF8') LIKE '%' || pg_temp.bg_offer(v_req, 1)::text || '%'));
    END LOOP;
    v_ok := v_states = ARRAY[
      'no secrets: 1:R1:offered queued=0', 'not https: 1:R1:offered queued=0', 'queue fails: 1:R1:offered queued=0'
    ];
    v_msg := array_to_string(v_states, '; ');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('N07', 'dispatch works when notifications are not set up or fail', 'offered to R1 three times, nothing queued', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_uid uuid; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    FOREACH v_uid IN ARRAY ARRAY['99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-000000000004', '99999999-0000-4000-8000-0000000000ff']::uuid[] LOOP
      PERFORM pg_temp.bg_session(v_uid, 'dddddddd-0000-4000-8000-000000000004');
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM public.register_push_device('FAKE-phone-9');
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    v_ok := v_states = ARRAY['42501', '42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G13', 'only recyclers can register a phone', 'ERROR 42501 three times (kitchen, plant, user without a profile)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_open text;
BEGIN
  BEGIN
    SELECT string_agg(x.role_name || ' ' || x.object, ', ')
    INTO v_open
    FROM (
      SELECT u.role_name, f.object
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY[
        'public.offer_push_targets(uuid)',
        'public.forget_push_device(text)',
        'public.trg_fn_pickup_offers_push()'
      ]) AS f (object)
      WHERE has_function_privilege(u.role_name, f.object, 'EXECUTE')
      UNION ALL
      SELECT u.role_name, 'push_devices'
      FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) AS u (role_name)
      WHERE has_table_privilege(u.role_name, 'public.push_devices', 'SELECT, INSERT, UPDATE, DELETE')
        OR has_any_column_privilege(u.role_name, 'public.push_devices', 'SELECT, INSERT, UPDATE')
      UNION ALL
      SELECT 'anon', 'register_push_device'
      WHERE has_function_privilege('anon', 'public.register_push_device(text)', 'EXECUTE')
      UNION ALL
      SELECT 'PUBLIC', 'push_devices without RLS'
      WHERE NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'public.push_devices'::regclass)
    ) AS x;
    v_ok := v_open IS NULL;
    v_msg := 'open: ' || COALESCE(v_open, 'none');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G14', 'no client reads the phones or calls the functions of offer-push', 'open: none', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 15. C: contamination rejection at pickup (0017)
-- ============================================================================

-- Request for Bin Alpha accepted by Recycler 1, with R1's claims left set.
CREATE OR REPLACE FUNCTION pg_temp.bg_accepted()
RETURNS uuid
LANGUAGE plpgsql
AS $f$
DECLARE
  v_req uuid;
BEGIN
  PERFORM pg_temp.bg_fixture();
  v_req := pg_temp.bg_new_request();
  PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
  PERFORM public.accept_offer(pg_temp.bg_offer(v_req, 1));
  RETURN v_req;
END;
$f$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_answer text; v_state text; v_req record; v_bin record; v_batches integer; v_events integer; v_active integer;
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    SET LOCAL ROLE authenticated;
    v_answer := public.reject_pickup(v_a, 'glass', E'  FAKE   broken\njars ');
    SELECT count(*) INTO v_active FROM public.get_my_active_pickup();
    RESET ROLE;
    v_state := pg_temp.bg_state(v_a);
    SELECT * INTO v_req FROM public.pickup_requests WHERE id = v_a;
    SELECT * INTO v_bin FROM public.bins WHERE id = v_req.bin_id;
    SELECT count(*) INTO v_batches FROM public.batches WHERE request_id = v_a;
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = v_a AND type = 'status_changed:rejected_contaminated'
      AND actor_id = '99999999-0000-4000-8000-000000000002';
    v_ok := v_answer = 'rejected' AND v_state = 'rejected_contaminated r1 | 1:R1:accepted'
      AND v_req.rejection_reason = 'glass' AND v_req.rejection_note = 'FAKE broken jars'
      AND v_req.rejected_at IS NOT NULL AND v_batches = 0 AND v_events = 1 AND v_active = 0
      AND v_bin.clean_confirmed = false AND v_bin.fill_level = 'p80_90';
    v_msg := format('%s [%s] %s/%s batches=%s events=%s active=%s clean=%s fill=%s', v_answer, v_state,
      v_req.rejection_reason, v_req.rejection_note, v_batches, v_events, v_active, v_bin.clean_confirmed, v_bin.fill_level);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C01', 'rejecting records the reason, creates no batch, and withdraws the confirmation', 'rejected, glass, tidy note, 0 batches, 1 event, not clean, still p80_90', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_seen text; v_other integer; v_before text; v_after text;
  c_bin constant uuid := '22222222-2222-4222-8222-222222222201';
  c_kitchen constant uuid := '99999999-0000-4000-8000-000000000001';
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    PERFORM public.reject_pickup(v_a, 'plastic', 'FAKE cups');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_other FROM public.pickup_requests WHERE id = v_a;
    RESET ROLE;
    PERFORM pg_temp.bg_claims(c_kitchen);
    SET LOCAL ROLE authenticated;
    SELECT rejection_reason::text || '/' || rejection_note INTO v_seen FROM public.pickup_requests WHERE id = v_a;
    BEGIN
      INSERT INTO public.pickup_requests (bin_id, created_by) VALUES (c_bin, c_kitchen);
      v_before := 'no error';
    EXCEPTION WHEN OTHERS THEN
      v_before := SQLSTATE;
    END;
    UPDATE public.bins SET clean_confirmed = true WHERE id = c_bin;
    INSERT INTO public.pickup_requests (bin_id, created_by) VALUES (c_bin, c_kitchen);
    RESET ROLE;
    SELECT r.status::text INTO v_after FROM public.pickup_requests AS r
    WHERE r.bin_id = c_bin AND r.id <> v_a AND r.status = 'pending_offer';
    v_ok := v_seen = 'plastic/FAKE cups' AND v_other = 0 AND v_before = '42501' AND v_after = 'pending_offer';
    v_msg := format('kitchen=%s R2_rows=%s unconfirmed=%s confirmed=%s', v_seen, v_other, v_before, v_after);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C02', 'the kitchen reads the reason and must confirm again before asking', 'plastic/FAKE cups; R2 0 rows; 42501, then pending_offer', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_states text[] := ARRAY[]::text[]; v_reason text;
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000003');
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.reject_pickup(v_a, 'metal');
    RESET ROLE;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.reject_pickup(gen_random_uuid(), 'metal');
    v_states := v_states || public.reject_pickup(v_a, 'glass');
    v_states := v_states || public.reject_pickup(v_a, 'metal', 'FAKE second');
    v_states := v_states || public.release_pickup(v_a);
    BEGIN
      PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    RESET ROLE;
    SELECT rejection_reason::text || COALESCE(rejection_note, '') INTO v_reason FROM public.pickup_requests WHERE id = v_a;
    v_ok := v_states = ARRAY['not_active', 'not_active', 'rejected', 'rejected', 'not_active', 'P0002'] AND v_reason = 'glass';
    v_msg := format('%s reason=%s', v_states, v_reason);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C03', 'only the recycler who accepted can reject; repeating changes nothing; it is final', 'R2 and unknown id not_active; rejected twice (glass stays); release not_active; QR P0002', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_late text; v_collected text; v_sa text; v_sb text; v_reopened text;
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    UPDATE public.pickup_requests SET pickup_deadline = clock_timestamp() - interval '1 second' WHERE id = v_a;
    SET LOCAL ROLE authenticated;
    v_late := public.reject_pickup(v_a, 'glass');
    RESET ROLE;
    v_sa := pg_temp.bg_state(v_a);
    PERFORM public.process_expired_offers();
    SET LOCAL ROLE authenticated;
    v_reopened := public.reject_pickup(v_a, 'glass');
    RESET ROLE;
    v_a := pg_temp.bg_accepted();
    SET LOCAL ROLE authenticated;
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    v_collected := public.reject_pickup(v_a, 'glass');
    RESET ROLE;
    v_sb := pg_temp.bg_state(v_a);
    v_ok := v_late = 'not_active' AND v_reopened = 'not_active' AND v_collected = 'not_active'
      AND v_sa = 'accepted r1 | 1:R1:accepted' AND v_sb = 'collected r1 | 1:R1:accepted';
    v_msg := format('late=%s [%s] reopened=%s collected=%s [%s]', v_late, v_sa, v_reopened, v_collected, v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C04', 'a pickup that is overdue, reopened, or collected cannot be rejected', 'not_active three times; nothing changes', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
  v_a uuid; v_states text[] := ARRAY[]::text[]; v_note text; v_state text;
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM public.reject_pickup(v_a, NULL);
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    BEGIN
      PERFORM public.reject_pickup(v_a, 'other', repeat('x', 141));
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    RESET ROLE;
    v_state := pg_temp.bg_state(v_a);
    SET LOCAL ROLE authenticated;
    v_states := v_states || public.reject_pickup(v_a, 'other', E' \n ');
    RESET ROLE;
    SELECT rejection_note INTO v_note FROM public.pickup_requests WHERE id = v_a;
    v_ok := v_states = ARRAY['22023', '22023', 'rejected'] AND v_note IS NULL AND v_state = 'accepted r1 | 1:R1:accepted';
    v_msg := format('%s note=%s', v_states, COALESCE(v_note, 'NULL'));
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C05', 'a reason is required and the note is short; a blank note is no note', 'ERROR 22023 twice, then rejected with NULL', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_b uuid; v_sb text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_fixture();
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000003';
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_claims(NULL);
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    SET LOCAL ROLE authenticated;
    PERFORM public.reject_pickup(v_a, 'metal');
    RESET ROLE;
    v_sb := pg_temp.bg_state(v_b);
    v_ok := v_sb = 'pending_offer r1 waited | 1:R1:offered';
    v_msg := format('B=[%s]', v_sb);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C06', 'rejecting frees the recycler for the waiting request', 'B offered to R1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_sql text; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    FOREACH v_sql IN ARRAY ARRAY[
      'status = ''rejected_contaminated''',
      'status = ''rejected_contaminated'', rejection_reason = ''glass''',
      'rejection_reason = ''glass'', rejected_at = now()',
      'rejection_note = ''FAKE''',
      'status = ''rejected_contaminated'', rejection_reason = ''glass'', rejected_at = now(), rejection_note = repeat(''x'', 141)'
    ] LOOP
      BEGIN
        EXECUTE 'UPDATE public.pickup_requests SET ' || v_sql || ' WHERE id = $1' USING v_a;
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
    END LOOP;
    v_ok := v_states = ARRAY['23514', '23514', '23514', '23514', '23514'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C07', 'a rejection always has a reason and a time, and nothing else has them', 'ERROR 23514 five times', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_answer text;
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    SET LOCAL ROLE authenticated;
    UPDATE public.profiles SET on_shift = false WHERE id = '99999999-0000-4000-8000-000000000002';
    v_answer := public.reject_pickup(v_a, 'plastic');
    RESET ROLE;
    v_ok := v_answer = 'rejected' AND pg_temp.bg_state(v_a) = 'rejected_contaminated r1 | 1:R1:accepted';
    v_msg := v_answer;
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('C08', 'a pickup kept after the shift can be rejected', 'rejected', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid;
  v_uid uuid; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    v_a := pg_temp.bg_accepted();
    FOREACH v_uid IN ARRAY ARRAY['99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-000000000004', '99999999-0000-4000-8000-0000000000ff']::uuid[] LOOP
      PERFORM pg_temp.bg_claims(v_uid);
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM public.reject_pickup(v_a, 'glass');
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    v_ok := v_states = ARRAY['42501', '42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G15', 'only recyclers can reject a pickup', 'ERROR 42501 three times (kitchen, plant, user without a profile)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_open text;
BEGIN
  BEGIN
    SELECT string_agg(x.object, ', ')
    INTO v_open
    FROM (
      SELECT u.role_name || ' ' || c.object || ' ' || p.privilege AS object
      FROM unnest(ARRAY['anon', 'authenticated']) AS u (role_name)
      CROSS JOIN unnest(ARRAY['rejection_reason', 'rejection_note', 'rejected_at']) AS c (object)
      CROSS JOIN unnest(ARRAY['INSERT', 'UPDATE']) AS p (privilege)
      WHERE has_column_privilege(u.role_name, 'public.pickup_requests', c.object, p.privilege)
      UNION ALL
      SELECT 'anon ' || f.object
      FROM unnest(ARRAY[
        'public.reject_pickup(uuid, public.contamination_reason, text)',
        'public.bin_ready_for_request(uuid)'
      ]) AS f (object)
      WHERE has_function_privilege('anon', f.object, 'EXECUTE')
    ) AS x;
    v_ok := v_open IS NULL;
    v_msg := 'open: ' || COALESCE(v_open, 'none');
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G16', 'clients cannot write the rejection columns, and anon cannot call the function', 'open: none', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 16. U: unattended pickups for the plant screen (0018)
-- ============================================================================

-- Simulates elapsed time for Bin Alpha: everything recorded so far gets older.
CREATE OR REPLACE FUNCTION pg_temp.bg_pass(p_elapsed interval)
RETURNS void
LANGUAGE plpgsql
AS $f$
DECLARE
  c_bin constant uuid := '22222222-2222-4222-8222-222222222201';
BEGIN
  UPDATE public.pickup_offers AS o
  SET offered_at = o.offered_at - p_elapsed, expires_at = o.expires_at - p_elapsed
  FROM public.pickup_requests AS r
  WHERE r.id = o.request_id AND r.bin_id = c_bin;
  UPDATE public.pickup_requests
  SET created_at = created_at - p_elapsed, updated_at = updated_at - p_elapsed,
      wait_started_at = wait_started_at - p_elapsed, pickup_deadline = pickup_deadline - p_elapsed
  WHERE bin_id = c_bin;
  UPDATE public.events SET at = at - p_elapsed
  WHERE entity = 'bin' AND entity_id = c_bin;
END;
$f$;

-- bg_fixture(), with nothing unattended and nothing recent in Bin Alpha.
CREATE OR REPLACE FUNCTION pg_temp.bg_unattended_fixture(p_on_shift boolean DEFAULT false)
RETURNS void
LANGUAGE plpgsql
AS $f$
BEGIN
  PERFORM pg_temp.bg_fixture();
  UPDATE public.pickup_requests SET status = 'cancelled'
  WHERE bin_id = '22222222-2222-4222-8222-222222222201' AND status = 'expired';
  PERFORM pg_temp.bg_pass('10 days');
  IF NOT p_on_shift THEN
    UPDATE public.profiles SET on_shift = false WHERE role = 'recycler';
  END IF;
END;
$f$;

-- What the plant sees of Bin Alpha: 'attempts=N', or 'none'.
CREATE OR REPLACE FUNCTION pg_temp.bg_unattended()
RETURNS text
LANGUAGE plpgsql
AS $f$
DECLARE
  v_ids uuid[];
  v_seen text;
BEGIN
  SELECT array_agg(r.id) INTO v_ids FROM public.pickup_requests AS r
  WHERE r.bin_id = '22222222-2222-4222-8222-222222222201';
  PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
  SET LOCAL ROLE authenticated;
  SELECT string_agg('attempts=' || u.attempts::text, ' ') INTO v_seen
  FROM public.get_unattended_pickups() AS u
  WHERE u.request_id = ANY (v_ids);
  RESET ROLE;
  PERFORM pg_temp.bg_claims(NULL);
  RETURN COALESCE(v_seen, 'none');
END;
$f$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_row record; v_at timestamptz;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    v_a := pg_temp.bg_new_request();
    SELECT created_at INTO v_at FROM public.pickup_requests WHERE id = v_a;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    SELECT * INTO v_row FROM public.get_unattended_pickups() AS u WHERE u.request_id = v_a;
    RESET ROLE;
    v_ok := pg_temp.bg_state(v_a) = 'expired r1 | none'
      AND v_row.organization_name = 'FAKE DATA - Demo Kitchen Alpha'
      AND v_row.bin_label = 'FAKE DATA - Bin Alpha 01'
      AND v_row.requested_at = v_at AND v_row.attempts = 1;
    v_msg := format('[%s] %s / %s / %s', pg_temp.bg_state(v_a), v_row.organization_name, v_row.bin_label, v_row.attempts);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U01', 'with nobody on shift the request expires at once and the plant sees it', 'kitchen, bin, time of the request, 1 attempt', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- Every other way in which a request ends without a recycler.
DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_i integer; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    -- Everybody declines.
    PERFORM pg_temp.bg_unattended_fixture(true);
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || ('one declined: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r2);
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 2));
    v_steps := v_steps || ('all declined: ' || pg_temp.bg_unattended());

    -- Nobody answers.
    PERFORM pg_temp.bg_unattended_fixture(true);
    v_a := pg_temp.bg_new_request();
    FOR v_i IN 1..2 LOOP
      PERFORM pg_temp.bg_age_offers(v_a, '61 seconds');
      PERFORM public.process_expired_offers();
    END LOOP;
    v_steps := v_steps || ('no answer: ' || pg_temp.bg_unattended());

    -- The only recycler stays busy for 10 minutes.
    PERFORM pg_temp.bg_unattended_fixture(true);
    UPDATE public.profiles SET on_shift = false WHERE id = c_r2;
    PERFORM pg_temp.bg_request_for('22222222-2222-4222-8222-222222222202');
    v_a := pg_temp.bg_new_request();
    v_steps := v_steps || ('waiting: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('11 minutes');
    PERFORM public.process_expired_offers();
    v_steps := v_steps || ('wait over: ' || pg_temp.bg_unattended());

    -- Accepted, then the only recycler releases it.
    PERFORM pg_temp.bg_unattended_fixture(true);
    UPDATE public.profiles SET on_shift = false WHERE id = c_r2;
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || ('accepted: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.release_pickup(v_a);
    v_steps := v_steps || ('released: ' || pg_temp.bg_unattended());

    -- Accepted, never collected.
    PERFORM pg_temp.bg_unattended_fixture(true);
    UPDATE public.profiles SET on_shift = false WHERE id = c_r2;
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_pass('3 hours');
    PERFORM pg_temp.bg_claims(NULL);
    PERFORM public.process_expired_offers();
    v_steps := v_steps || ('overdue: ' || pg_temp.bg_unattended());

    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'one declined: none; all declined: attempts=1; no answer: attempts=1; waiting: none; wait over: attempts=1; accepted: none; released: attempts=1; overdue: attempts=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U02', 'a request is unattended only when the search is over, whatever the way', 'listed after: all declined, no answer, wait over, released, overdue', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_i integer; v_steps text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    -- 5 offers in one round: three invented ones and the two fake recyclers.
    PERFORM pg_temp.bg_unattended_fixture(true);
    v_a := pg_temp.bg_new_request();
    UPDATE public.pickup_offers SET rank = 5 WHERE request_id = v_a;
    INSERT INTO public.pickup_offers (request_id, recycler_id, rank, offered_at, expires_at, status)
    SELECT v_a, p.id, row_number() OVER (ORDER BY p.id), now() - interval '9 minutes', now() - interval '8 minutes', 'expired'
    FROM public.profiles AS p
    WHERE p.id IN ('99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-000000000004', '99999999-0000-4000-8000-000000000005');
    INSERT INTO public.pickup_offers (request_id, recycler_id, rank, offered_at, expires_at, status)
    SELECT v_a, p.id, 4, now() - interval '9 minutes', now() - interval '8 minutes', 'expired'
    FROM public.profiles AS p
    WHERE p.id::text NOT LIKE '99999999-0000-4000-8000-00000000000_'
    LIMIT 1;
    GET DIAGNOSTICS v_i = ROW_COUNT;
    IF v_i = 0 THEN
      -- Only the 5 fake users exist: one more, rolled back with the rest.
      INSERT INTO auth.users (id, aud, role, email)
      VALUES ('99999999-0000-4000-8000-0000000000aa', 'authenticated', 'authenticated', 'fake-extra@example.invalid');
      INSERT INTO public.profiles (id, role, display_name)
      VALUES ('99999999-0000-4000-8000-0000000000aa', 'distributor', 'FAKE DATA - Extra');
      INSERT INTO public.pickup_offers (request_id, recycler_id, rank, offered_at, expires_at, status)
      VALUES (v_a, '99999999-0000-4000-8000-0000000000aa', 4, now() - interval '9 minutes', now() - interval '8 minutes', 'expired');
    END IF;
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000002');
    PERFORM public.decline_offer(pg_temp.bg_offer(v_a, 5));
    SELECT count(*) INTO v_i FROM public.pickup_offers WHERE request_id = v_a;
    v_msg := format('offers=%s status=%s %s', v_i,
      (SELECT status FROM public.pickup_requests WHERE id = v_a), pg_temp.bg_unattended());
    v_ok := v_msg = 'offers=5 status=expired attempts=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U03', 'after 5 offers the request is unattended, although Recycler 2 is free', 'offers=5, expired, 1 attempt', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    PERFORM pg_temp.bg_new_request();
    PERFORM pg_temp.bg_pass('1 hour');
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('twice: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    INSERT INTO public.recycler_locations (user_id, location)
    VALUES (c_r1, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'))
    ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;
    v_a := pg_temp.bg_new_request();
    v_steps := v_steps || ('asked again: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || ('accepted: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    v_steps := v_steps || ('collected: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('next time: ' || pg_temp.bg_unattended());
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'twice: attempts=2; asked again: none; accepted: none; collected: none; next time: attempts=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U04', 'a new request or a collection removes the case, and a collection restarts the count', '2; none three times; 1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_steps text[] := ARRAY[]::text[];
  c_bin constant uuid := '22222222-2222-4222-8222-222222222201';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    PERFORM pg_temp.bg_new_request();
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.bins SET fill_level = 'p75' WHERE id = c_bin;
    v_steps := v_steps || ('75 %: ' || pg_temp.bg_unattended());
    UPDATE public.bins SET fill_level = 'empty' WHERE id = c_bin;
    v_steps := v_steps || ('empty: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.bins SET fill_level = 'p80_90' WHERE id = c_bin;
    v_steps := v_steps || ('full again: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('asked: ' || pg_temp.bg_unattended());
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = '75 %: attempts=1; empty: none; full again: none; asked: attempts=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U05', 'a bin emptied some other way leaves the list and starts a new count', '1; none; none; 1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    PERFORM pg_temp.bg_new_request();
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    INSERT INTO public.recycler_locations (user_id, location)
    VALUES (c_r1, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'))
    ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;
    v_a := pg_temp.bg_new_request();
    UPDATE public.pickup_requests SET status = 'cancelled' WHERE id = v_a;
    v_steps := v_steps || ('cancelled: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('asked: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    INSERT INTO public.recycler_locations (user_id, location)
    VALUES (c_r1, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'))
    ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM public.reject_pickup(v_a, 'glass');
    v_steps := v_steps || ('rejected: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('asked: ' || pg_temp.bg_unattended());
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'cancelled: none; asked: attempts=2; rejected: none; asked: attempts=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U06', 'cancelling keeps the count; a rejection, where somebody did go, restarts it', 'none; 2; none; 1', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_b uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    PERFORM pg_temp.bg_new_request();
    -- The second request waited for the first: it is newer, with an earlier time.
    UPDATE public.profiles SET on_shift = true WHERE id = c_r1;
    INSERT INTO public.recycler_locations (user_id, location)
    VALUES (c_r1, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'))
    ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;
    v_b := pg_temp.bg_request_for('22222222-2222-4222-8222-222222222201', '2 seconds');
    v_steps := v_steps || ('searching: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_b, 1));
    v_steps := v_steps || ('accepted: ' || pg_temp.bg_unattended());
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');
    v_steps := v_steps || ('collected: ' || pg_temp.bg_unattended());
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'searching: none; accepted: none; collected: none';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U07', 'an active request hides the case even when its time is earlier', 'none three times', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_requests integer; v_orgs integer; v_bins integer; v_events integer; v_columns text;
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000004');
    SET LOCAL ROLE authenticated;
    SELECT count(*) INTO v_requests FROM public.pickup_requests WHERE id = v_a;
    SELECT count(*) INTO v_orgs FROM public.organizations WHERE kind = 'kitchen';
    SELECT count(*) INTO v_bins FROM public.bins AS b
    WHERE NOT EXISTS (SELECT 1 FROM public.pickup_requests AS r JOIN public.batches AS t ON t.request_id = r.id WHERE r.bin_id = b.id);
    SELECT count(*) INTO v_events FROM public.events WHERE entity_id = v_a;
    RESET ROLE;
    SELECT string_agg(a.name || ' ' || a.type::regtype::text, ', ' ORDER BY a.ord) INTO v_columns
    FROM pg_catalog.pg_proc AS p
    CROSS JOIN LATERAL unnest(p.proargnames, p.proallargtypes, p.proargmodes) WITH ORDINALITY AS a (name, type, mode, ord)
    WHERE p.oid = 'public.get_unattended_pickups()'::regprocedure AND a.mode = 't';
    v_ok := v_requests = 0 AND v_orgs = 0 AND v_bins = 0 AND v_events = 0
      AND v_columns = 'request_id uuid, organization_name text, bin_label text, requested_at timestamp with time zone, attempts integer';
    v_msg := format('requests=%s kitchens=%s bins=%s events=%s columns: %s', v_requests, v_orgs, v_bins, v_events, v_columns);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('U08', 'the plant still reads none of it in the tables, and the function gives only 5 columns', '0 rows four times; no coordinates or contact data', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_uid uuid; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    PERFORM pg_temp.bg_new_request();
    FOREACH v_uid IN ARRAY ARRAY[
      '99999999-0000-4000-8000-000000000001', '99999999-0000-4000-8000-000000000002',
      '99999999-0000-4000-8000-000000000005', '99999999-0000-4000-8000-0000000000ff', NULL
    ]::uuid[] LOOP
      PERFORM pg_temp.bg_claims(v_uid);
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM * FROM public.get_unattended_pickups();
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    -- An administrator is not the plant either.
    UPDATE public.profiles SET role = 'admin' WHERE id = '99999999-0000-4000-8000-000000000005';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000005');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM * FROM public.get_unattended_pickups();
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    RESET ROLE;
    v_ok := v_states = ARRAY['42501', '42501', '42501', '42501', '42501', '42501'];
    v_msg := format('states=%s', v_states);
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G17', 'only the plant reads the unattended pickups', 'ERROR 42501 six times (kitchen, recycler, distributor, no profile, no user, admin)', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text;
BEGIN
  BEGIN
    SELECT p.prosecdef AND p.provolatile = 's' AND p.proconfig = ARRAY['search_path=""']
      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      format('definer=%s volatility=%s config=%s anon=%s', p.prosecdef, p.provolatile, p.proconfig, has_function_privilege('anon', p.oid, 'EXECUTE'))
    INTO v_ok, v_msg
    FROM pg_catalog.pg_proc AS p
    WHERE p.oid = 'public.get_unattended_pickups()'::regprocedure;
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G18', 'the function only reads, with a fixed search_path, and anon cannot call it', 'definer, stable, empty search_path, anon=f', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 17. F: late and repeated sends from the offline queue (0019)
-- ============================================================================

-- save_bin_state() for Bin Alpha as the fake kitchen: 'saved', or the reason.
CREATE OR REPLACE FUNCTION pg_temp.bg_save(
  p_level public.fill_level, p_clean boolean, p_base timestamptz, p_request uuid, p_change uuid,
  OUT outcome text, OUT version timestamptz
)
LANGUAGE plpgsql
AS $f$
BEGIN
  PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
  SET LOCAL ROLE authenticated;
  SELECT s.outcome, s.version INTO outcome, version
  FROM public.save_bin_state('22222222-2222-4222-8222-222222222201', p_level, p_clean, p_base, p_request, p_change) AS s;
  RESET ROLE;
  PERFORM pg_temp.bg_claims(NULL);
END;
$f$;

-- collect_pickup() as one of the fake users.
CREATE OR REPLACE FUNCTION pg_temp.bg_collect(p_uid uuid, p_request uuid, p_qr text)
RETURNS text
LANGUAGE plpgsql
AS $f$
DECLARE
  v_answer text;
BEGIN
  PERFORM pg_temp.bg_claims(p_uid);
  SET LOCAL ROLE authenticated;
  v_answer := public.collect_pickup(p_request, p_qr);
  RESET ROLE;
  PERFORM pg_temp.bg_claims(NULL);
  RETURN v_answer;
END;
$f$;

-- Bin Alpha as the kitchen sees it: version and last request.
CREATE OR REPLACE FUNCTION pg_temp.bg_seen(OUT version timestamptz, OUT request uuid)
LANGUAGE sql
AS $f$
  SELECT b.updated_at, (
    SELECT r.id FROM public.pickup_requests AS r WHERE r.bin_id = b.id ORDER BY r.created_at DESC LIMIT 1
  )
  FROM public.bins AS b WHERE b.id = '22222222-2222-4222-8222-222222222201';
$f$;

CREATE OR REPLACE FUNCTION pg_temp.bg_bin()
RETURNS text
LANGUAGE sql
AS $f$
  SELECT b.fill_level::text || ' ' || b.clean_confirmed::text
  FROM public.bins AS b WHERE b.id = '22222222-2222-4222-8222-222222222201';
$f$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_seen record; v_a record; v_b record; v_c record; v_events integer;
  c_one constant uuid := '77777777-0000-4000-8000-000000000001';
  c_two constant uuid := '77777777-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    v_seen := pg_temp.bg_seen();
    v_a := pg_temp.bg_save('p75', false, v_seen.version, v_seen.request, c_one);
    -- The reply was lost: the same send again.
    v_b := pg_temp.bg_save('p75', false, v_seen.version, v_seen.request, c_one);
    SELECT count(*) INTO v_events FROM public.events
    WHERE entity_id = '22222222-2222-4222-8222-222222222201' AND type = 'fill_level_changed:p75' AND at = now();
    -- The next change starts from the version of the first.
    v_c := pg_temp.bg_save('p80_90', true, v_b.version, v_seen.request, c_two);
    v_ok := v_a.outcome = 'saved' AND v_b.outcome = 'saved' AND v_a.version = v_b.version
      AND v_events = 1 AND v_c.outcome = 'saved' AND v_c.version <> v_a.version
      AND pg_temp.bg_bin() = 'p80_90 true' AND (pg_temp.bg_seen()).version = v_c.version;
    v_msg := format('%s, %s (same version=%s), events=%s, next %s, bin %s', v_a.outcome, v_b.outcome, v_a.version = v_b.version, v_events, v_c.outcome, pg_temp.bg_bin());
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F01', 'a bin change sent twice is saved once, and the next one continues from it', 'saved twice with one version and one event; then saved', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_seen record; v_one record; v_steps text[] := ARRAY[]::text[];
  c_bin constant uuid := '22222222-2222-4222-8222-222222222201';
  c_one constant uuid := '77777777-0000-4000-8000-000000000001';
  c_two constant uuid := '77777777-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    v_seen := pg_temp.bg_seen();
    -- An earlier app version, or another device, changes the bin directly.
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    UPDATE public.bins SET fill_level = 'p50', clean_confirmed = false, updated_at = now() + interval '1 second' WHERE id = c_bin;
    RESET ROLE;
    v_steps := v_steps || ((pg_temp.bg_save('p80_90', true, v_seen.version, v_seen.request, c_one)).outcome || ' / ' || pg_temp.bg_bin());
    -- Saved, then changed by someone else: repeating it does not undo that, and
    -- its version is no base for the next change.
    v_seen := pg_temp.bg_seen();
    v_one := pg_temp.bg_save('p75', false, v_seen.version, v_seen.request, c_one);
    UPDATE public.bins SET fill_level = 'empty', updated_at = now() + interval '2 seconds' WHERE id = c_bin;
    v_one := pg_temp.bg_save('p75', false, v_seen.version, v_seen.request, c_one);
    v_steps := v_steps || ('repeated ' || v_one.outcome || ' / ' || pg_temp.bg_bin());
    v_steps := v_steps || ('next ' || (pg_temp.bg_save('p80_90', true, v_one.version, v_seen.request, c_two)).outcome || ' / ' || pg_temp.bg_bin());
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'changed / p50 false; repeated saved / empty false; next changed / empty false';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F02', 'a late bin change never replaces a newer one', 'changed; the newer state stays every time', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- The bin row does not change when somebody asks, so the request counts too.
DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_seen record; v_a uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_one constant uuid := '77777777-0000-4000-8000-000000000001';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture(true);
    v_seen := pg_temp.bg_seen();
    v_a := pg_temp.bg_new_request();
    v_steps := v_steps || ('searching: ' || (pg_temp.bg_save('empty', false, v_seen.version, v_seen.request, c_one)).outcome);
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || ('accepted: ' || (pg_temp.bg_save('empty', false, v_seen.version, v_seen.request, c_one)).outcome);
    PERFORM pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    v_steps := v_steps || ('collected: ' || (pg_temp.bg_save('p80_90', true, v_seen.version, v_seen.request, c_one)).outcome || ' / ' || pg_temp.bg_bin());

    PERFORM pg_temp.bg_unattended_fixture(true);
    v_seen := pg_temp.bg_seen();
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM public.reject_pickup(v_a, 'glass');
    v_steps := v_steps || ('rejected: ' || (pg_temp.bg_save('p80_90', true, v_seen.version, v_seen.request, c_one)).outcome || ' / ' || pg_temp.bg_bin());

    -- Asked from another device and nobody came: the bin row is untouched.
    PERFORM pg_temp.bg_unattended_fixture();
    v_seen := pg_temp.bg_seen();
    PERFORM pg_temp.bg_new_request();
    v_steps := v_steps || ('expired: ' || (pg_temp.bg_save('p50', false, v_seen.version, v_seen.request, c_one)).outcome || ' / ' || pg_temp.bg_bin());
    v_seen := pg_temp.bg_seen();
    v_steps := v_steps || ('seen: ' || (pg_temp.bg_save('p50', false, v_seen.version, v_seen.request, c_one)).outcome);

    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'searching: request_active; accepted: request_active; collected: collected / empty false; rejected: rejected / p80_90 false; expired: changed / p80_90 true; seen: saved';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F03', 'a request made meanwhile also counts as newer, and the answer says what happened', 'request_active twice, collected, rejected, changed; saved once it was seen', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_batches integer; v_events integer; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture(true);
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, 'not this bin');
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, NULL);
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, '  FAKE-BIOGRID-BIN-001 ');
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    -- Also off shift.
    UPDATE public.profiles SET on_shift = false WHERE id = c_r1;
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    SELECT count(*) INTO v_batches FROM public.batches WHERE request_id = v_a;
    SELECT count(*) INTO v_events FROM public.events AS e
    JOIN public.batches AS b ON b.id = e.entity_id WHERE b.request_id = v_a AND e.type = 'batch_created';
    v_msg := format('%s; batches=%s events=%s', array_to_string(v_steps, ', '), v_batches, v_events);
    v_ok := v_msg = 'wrong_code, wrong_code, collected, collected, collected; batches=1 events=1';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F04', 'repeating a recorded QR code succeeds with a single batch', 'wrong_code twice, collected three times, 1 batch', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture(true);
    UPDATE public.profiles SET on_shift = false WHERE id = c_r2;
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    PERFORM pg_temp.bg_pass('3 hours');
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    -- The sweep takes it away, and the same code arrives again.
    PERFORM public.process_expired_offers();
    v_steps := v_steps || pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    v_msg := format('%s; batches=%s; bin %s', array_to_string(v_steps, ', '),
      (SELECT count(*) FROM public.batches WHERE request_id = v_a), pg_temp.bg_bin());
    v_ok := v_msg = 'overdue, not_active; batches=0; bin p80_90 true';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F05', 'a QR code that arrives after the deadline is refused, before and after the sweep', 'overdue, not_active, no batch', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_a uuid; v_b uuid; v_steps text[] := ARRAY[]::text[];
  c_r1 constant uuid := '99999999-0000-4000-8000-000000000002';
  c_r2 constant uuid := '99999999-0000-4000-8000-000000000003';
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture(true);
    UPDATE public.profiles SET on_shift = false WHERE id = c_r2;
    v_a := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_a, 1));
    v_steps := v_steps || ('other recycler ' || pg_temp.bg_collect(c_r2, v_a, 'FAKE-BIOGRID-BIN-001'));
    PERFORM pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001');
    -- The same recycler accepts the same bin again, and the old code repeats.
    PERFORM pg_temp.bg_pass('1 hour');
    UPDATE public.bins SET fill_level = 'p80_90', clean_confirmed = true WHERE id = '22222222-2222-4222-8222-222222222201';
    v_b := pg_temp.bg_new_request();
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.accept_offer(pg_temp.bg_offer(v_b, 1));
    v_steps := v_steps || ('old code ' || pg_temp.bg_collect(c_r1, v_a, 'FAKE-BIOGRID-BIN-001'));
    v_steps := v_steps || ('new pickup ' || (SELECT status::text FROM public.pickup_requests WHERE id = v_b));
    -- Released: the code of that pickup no longer counts.
    PERFORM pg_temp.bg_claims(c_r1);
    PERFORM public.release_pickup(v_b);
    v_steps := v_steps || ('released ' || pg_temp.bg_collect(c_r1, v_b, 'FAKE-BIOGRID-BIN-001'));
    v_steps := v_steps || ('unknown ' || pg_temp.bg_collect(c_r1, '77777777-0000-4000-8000-0000000000ff', 'FAKE-BIOGRID-BIN-001'));
    v_msg := array_to_string(v_steps, '; ');
    v_ok := v_msg = 'other recycler not_active; old code collected; new pickup accepted; released not_active; unknown not_active';
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('F06', 'a code counts only for the pickup it was scanned for', 'an old code does not collect a later pickup of the same bin', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_uid uuid; v_seen record; v_states text[] := ARRAY[]::text[];
BEGIN
  BEGIN
    PERFORM pg_temp.bg_unattended_fixture();
    v_seen := pg_temp.bg_seen();
    -- Recycler, plant, distributor, no profile, no user.
    FOREACH v_uid IN ARRAY ARRAY[
      '99999999-0000-4000-8000-000000000002', '99999999-0000-4000-8000-000000000004',
      '99999999-0000-4000-8000-000000000005', '99999999-0000-4000-8000-0000000000ff', NULL
    ]::uuid[] LOOP
      PERFORM pg_temp.bg_claims(v_uid);
      SET LOCAL ROLE authenticated;
      BEGIN
        PERFORM * FROM public.save_bin_state('22222222-2222-4222-8222-222222222201', 'empty', false, v_seen.version, v_seen.request, gen_random_uuid());
        v_states := v_states || 'no error'::text;
      EXCEPTION WHEN OTHERS THEN
        v_states := v_states || SQLSTATE;
      END;
      RESET ROLE;
    END LOOP;
    -- A kitchen on a bin of another organization.
    INSERT INTO public.organizations (id, name, kind) VALUES ('77777777-0000-4000-8000-0000000000aa', 'FAKE DATA - Other', 'kitchen');
    UPDATE public.bins SET org_id = '77777777-0000-4000-8000-0000000000aa' WHERE id = '22222222-2222-4222-8222-222222222201';
    PERFORM pg_temp.bg_claims('99999999-0000-4000-8000-000000000001');
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM * FROM public.save_bin_state('22222222-2222-4222-8222-222222222201', 'empty', false, v_seen.version, v_seen.request, gen_random_uuid());
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    -- Not a recycler.
    BEGIN
      PERFORM public.collect_pickup(v_seen.request, 'FAKE-BIOGRID-BIN-001');
      v_states := v_states || 'no error'::text;
    EXCEPTION WHEN OTHERS THEN
      v_states := v_states || SQLSTATE;
    END;
    RESET ROLE;
    v_ok := v_states = ARRAY['42501', '42501', '42501', '42501', '42501', '42501', '42501']
      AND pg_temp.bg_bin() = 'p80_90 true';
    v_msg := format('states=%s bin %s', v_states, pg_temp.bg_bin());
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G19', 'only the bin''s own kitchen saves its state, and only a recycler collects', 'ERROR 42501 seven times, bin unchanged', COALESCE(v_ok, false), v_msg);
END;
$t$;

DO $t$
DECLARE
  v_ok boolean := false; v_msg text; v_functions integer; v_open text;
BEGIN
  BEGIN
    SELECT count(*) FILTER (WHERE p.prosecdef AND p.proconfig = ARRAY['search_path=""']
        AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
        AND NOT has_function_privilege('anon', p.oid, 'EXECUTE'))
    INTO v_functions
    FROM pg_catalog.pg_proc AS p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('save_bin_state', 'collect_pickup');
    SELECT string_agg(r.role || ' ' || c.col || ' ' || v.privilege, ', ') INTO v_open
    FROM (VALUES ('anon'), ('authenticated')) AS r (role)
    CROSS JOIN (VALUES ('last_change_id'), ('last_change_at')) AS c (col)
    CROSS JOIN (VALUES ('INSERT'), ('UPDATE')) AS v (privilege)
    WHERE has_column_privilege(r.role, 'public.bins', c.col, v.privilege);
    v_ok := v_functions = 2 AND v_open IS NULL;
    v_msg := format('functions=%s open: %s', v_functions, COALESCE(v_open, 'none'));
    RAISE EXCEPTION USING ERRCODE = 'BG001';
  EXCEPTION
    WHEN SQLSTATE 'BG001' THEN NULL;
    WHEN OTHERS THEN v_ok := false; v_msg := SQLSTATE || ': ' || SQLERRM;
  END;
  PERFORM pg_temp.bg_report('G20', 'definer functions with a fixed search_path, closed to anon; clients cannot write the change columns', 'functions=2 open: none', COALESCE(v_ok, false), v_msg);
END;
$t$;

-- ============================================================================
-- 18. Result table (must stay the last statement)
-- ============================================================================
SELECT
  r.id,
  r.descripcion AS "descripción",
  r.esperado,
  r.resultado,
  r.mensaje
FROM pg_temp.bg_results AS r
ORDER BY r.ord;
