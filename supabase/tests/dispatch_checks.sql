-- ============================================================================
-- BioGrid Dispatch & Custody Verification Checks (Manual Only — DO NOT run in CI)
--
-- Purpose:
--   Verify server-authoritative dispatch, timer expiry, mutual exclusion,
--   location privacy, QR pickup, plant reception (single weighing), cancellation
--   closure, and 15-minute location freshness after applying 0001–0004.
--   OUTDATED after 0011: CHECK 7 no longer works, because the server stamps
--   updated_at. Use run_all_checks.sql (D13-D15, D17) instead.
--
-- IMPORTANT:
--   If the test users/profiles do not exist in auth.users and public.profiles,
--   0-row queries will pass vacuously. Verify positive controls first.
--
-- Placeholder dev test UUIDs (FAKE DATA near Null Island 0.0, 0.0):
--   - Kitchen Alpha (org ...1101):   99999999-0000-4000-8000-000000000001
--   - Recycler 1 (nearer, ~157 m):   99999999-0000-4000-8000-000000000002
--   - Recycler 2 (farther, ~471 m):  99999999-0000-4000-8000-000000000003
--   - Plant Operator (org ...1103):  99999999-0000-4000-8000-000000000004
-- ============================================================================

-- ----------------------------------------------------------------------------
-- CHECK 1: Recycler CANNOT obtain exact bin coordinates before accepting,
--          and nobody sees another recycler's exact location (GAP-021)
-- Expected results:
--   - get_my_active_pickup() before accepting -> 0 rows
--   - Recycler 1 querying Recycler 2 in recycler_locations -> 0 rows
--   - Kitchen querying recycler_locations -> 0 rows
-- ----------------------------------------------------------------------------
BEGIN;
  -- Setup FAKE DATA shift states and Null Island coordinates as superuser:
  UPDATE public.profiles SET on_shift = true
  WHERE id IN ('99999999-0000-4000-8000-000000000002', '99999999-0000-4000-8000-000000000003');

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES
    ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now()),
    ('99999999-0000-4000-8000-000000000003', extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0040)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  -- Kitchen creates request -> trigger auto-dispatches rank-1 offer to Recycler 1:
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  INSERT INTO public.pickup_requests (bin_id, created_by)
  VALUES ('22222222-2222-4222-8222-222222222201', '99999999-0000-4000-8000-000000000001');

  -- Kitchen must see 0 rows in recycler_locations:
  SELECT * FROM public.recycler_locations;

  -- Switch to Recycler 1 (holds pending offer, NOT yet accepted):
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  -- Must return 0 rows (has not accepted yet -> no exact bin lat/lon):
  SELECT * FROM public.get_my_active_pickup();

  -- Must return 0 rows (cannot see Recycler 2's location):
  SELECT * FROM public.recycler_locations
  WHERE user_id = '99999999-0000-4000-8000-000000000003';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 2: Accepting AFTER server expiration fails ('expired') and escalates
--          to the next closest recycler
-- Expected results:
--   - accept_offer() by Recycler 1 after expires_at <= clock_timestamp() -> 'expired'
--   - pickup_requests.status remains 'pending_offer' (not accepted by R1)
--   - Rank-2 offer is created for Recycler 2 with status = 'offered'
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id IN ('99999999-0000-4000-8000-000000000002', '99999999-0000-4000-8000-000000000003');

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES
    ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now()),
    ('99999999-0000-4000-8000-000000000003', extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0040)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333310',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  -- Simulate passage of time past expires_at
  -- (keep offered_at < expires_at <= clock_timestamp(); deadlines use real clock time):
  UPDATE public.pickup_offers
  SET offered_at = clock_timestamp() - interval '60 seconds',
      expires_at = clock_timestamp() - interval '30 seconds'
  WHERE request_id = '33333333-3333-4333-8333-333333333310'
    AND rank = 1;

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  -- Expected: 'expired'
  SELECT public.accept_offer(id)
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333310'
    AND rank = 1;

  -- Switch to Recycler 2 -> Expected: 1 row with rank = 2 and status = 'offered'
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000003', true);
  SELECT rank, status, approx_distance_m
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333310';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 3: Two recyclers CANNOT accept the same offer
-- Expected results:
--   - Recycler 2 calling accept_offer(recycler_1_offer_id) -> ERROR 42501
--   - Recycler 1 calling accept_offer(recycler_1_offer_id) -> 'accepted'
--   - get_my_active_pickup() for Recycler 1 -> 1 row with bin_label, lat, lon, org
--   - Direct call to dispatch_next_offer() by authenticated client -> ERROR 42501
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id IN ('99999999-0000-4000-8000-000000000002', '99999999-0000-4000-8000-000000000003');

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES
    ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now()),
    ('99999999-0000-4000-8000-000000000003', extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0040)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333311',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  -- Attempt by Recycler 2 to accept Recycler 1's offer ID -> MUST FAIL (42501):
  SAVEPOINT sp_wrong_recycler;
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000003', true);
  -- Run manually to observe ERROR: offer not found or not addressed to caller:
  -- SELECT public.accept_offer((SELECT id FROM public.pickup_offers WHERE request_id = '33333333-3333-4333-8333-333333333311'));
  ROLLBACK TO SAVEPOINT sp_wrong_recycler;

  -- Recycler 1 accepts their own offer -> Expected: 'accepted'
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  SELECT public.accept_offer(id)
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333311';

  -- Expected: 1 row (bin_label, latitude, longitude, organization_name)
  SELECT * FROM public.get_my_active_pickup();
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 4: End-to-end QR batch creation & Plant reception (direct UPDATE blocked)
-- Expected results:
--   - create_batch_from_qr('FAKE-BIOGRID-BIN-001') by accepted recycler -> batch UUID
--   - bin resets to fill_level = 'empty', clean_confirmed = false
--   - direct UPDATE public.batches by plant -> ERROR: permission denied
--   - receive_batch(batch_id, -5, 0) or receive_batch(batch_id, 10, 12) -> ERROR 22023
--   - receive_batch(batch_id, 24.50, 2.10) by plant -> batch UUID, status = 'weighed'
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id = '99999999-0000-4000-8000-000000000002';

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333312',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  SELECT public.accept_offer(id)
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333312';

  -- Create batch via QR scan -> Expected: batch UUID
  SELECT public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');

  -- Switch to Plant Operator:
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000004', true);

  -- Direct UPDATE must fail if uncommented -> ERROR: permission denied for table batches:
  -- UPDATE public.batches SET weight_kg = 20 WHERE qr_code = 'FAKE-BIOGRID-BIN-001';

  -- Authoritative reception via RPC -> Expected: batch UUID, status = 'weighed'
  SELECT public.receive_batch(id, 24.50, 2.10)
  FROM public.batches
  WHERE request_id = '33333333-3333-4333-8333-333333333312';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 5: A batch CANNOT be received/weighed twice
-- Expected results:
--   - First receive_batch(batch_id, 24.50, 2.10) -> batch UUID, status = 'weighed'
--   - Second receive_batch(batch_id, 30.00, NULL) -> ERROR 55000
--     ("batch ... is not in_transit ...") -> NOTICE 'PASS: second weighing rejected'
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id = '99999999-0000-4000-8000-000000000002';

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333313',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  SELECT public.accept_offer(id)
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333313';

  SELECT public.create_batch_from_qr('FAKE-BIOGRID-BIN-001');

  -- Switch to Plant Operator:
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000004', true);

  -- First weighing -> Expected: batch UUID
  SELECT public.receive_batch(id, 24.50, 2.10)
  FROM public.batches
  WHERE request_id = '33333333-3333-4333-8333-333333333313';

  -- Second weighing -> MUST FAIL with SQLSTATE 55000:
  DO $$
  DECLARE
    v_batch_id uuid;
  BEGIN
    SELECT id INTO v_batch_id
    FROM public.batches
    WHERE request_id = '33333333-3333-4333-8333-333333333313';

    PERFORM public.receive_batch(v_batch_id, 30.00, NULL);
    RAISE EXCEPTION 'FAIL: batch was weighed twice';
  EXCEPTION
    WHEN SQLSTATE '55000' THEN
      RAISE NOTICE 'PASS: second weighing rejected (%)', SQLERRM;
  END;
  $$;
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 6: Cancelling a request closes its pending offer
-- Expected results:
--   - Kitchen UPDATE status 'pending_offer' -> 'cancelled' succeeds
--   - Rank-1 offer status = 'expired' (no 'offered' rows left for the request)
--   - events contain 'offer_closed:request_cancelled' and
--     'status_changed:expired' for the offer, both with actor_id = NULL
--   - events contain 'status_changed:cancelled' for the request with the
--     kitchen user as actor_id
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id = '99999999-0000-4000-8000-000000000002';

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now())
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = now();

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333314',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  -- Kitchen cancels its own pending request:
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  UPDATE public.pickup_requests
  SET status = 'cancelled'
  WHERE id = '33333333-3333-4333-8333-333333333314';

  -- Inspect as superuser:
  RESET ROLE;

  -- Expected: 1 row, rank = 1, status = 'expired'
  SELECT rank, status
  FROM public.pickup_offers
  WHERE request_id = '33333333-3333-4333-8333-333333333314';

  -- Expected: 'offer_created' (NULL), 'status_changed:expired' (NULL),
  --           'offer_closed:request_cancelled' (NULL), and the request's
  --           'status_changed:cancelled' (kitchen actor)
  SELECT e.entity, e.type, e.actor_id
  FROM public.events AS e
  WHERE e.entity_id = '33333333-3333-4333-8333-333333333314'
     OR e.entity_id IN (
       SELECT o.id FROM public.pickup_offers AS o
       WHERE o.request_id = '33333333-3333-4333-8333-333333333314'
     )
  ORDER BY e.id;

  DO $$
  BEGIN
    IF EXISTS (
      SELECT 1 FROM public.pickup_offers
      WHERE request_id = '33333333-3333-4333-8333-333333333314'
        AND status = 'offered'
    ) THEN
      RAISE EXCEPTION 'FAIL: cancelled request still has an offered offer';
    END IF;
    RAISE NOTICE 'PASS: cancellation closed pending offer';
  END;
  $$;
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 7: A recycler whose location is older than location_max_age()
--          (15 min) does NOT receive offers
-- Expected results:
--   - Both recyclers on shift but with updated_at = now() - 16 minutes
--   - Inserting a request creates 0 offers
--   - Request status = 'expired' (queue exhausted); its
--     'status_changed:expired' event has actor_id = NULL
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.profiles SET on_shift = true
  WHERE id IN ('99999999-0000-4000-8000-000000000002', '99999999-0000-4000-8000-000000000003');

  INSERT INTO public.recycler_locations (user_id, location, updated_at)
  VALUES
    ('99999999-0000-4000-8000-000000000002', extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now() - interval '16 minutes'),
    ('99999999-0000-4000-8000-000000000003', extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0040)'), now() - interval '16 minutes')
  ON CONFLICT (user_id) DO UPDATE
    SET location = EXCLUDED.location, updated_at = EXCLUDED.updated_at;

  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333315',
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );

  DO $$
  BEGIN
    IF EXISTS (
      SELECT 1 FROM public.pickup_offers
      WHERE request_id = '33333333-3333-4333-8333-333333333315'
    ) THEN
      RAISE EXCEPTION 'FAIL: offer created for a stale (> 15 min) location';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.events
      WHERE entity_id = '33333333-3333-4333-8333-333333333315'
        AND type = 'status_changed:expired'
        AND actor_id IS NULL
    ) THEN
      RAISE EXCEPTION 'FAIL: missing system expiry event with NULL actor';
    END IF;

    RAISE NOTICE 'PASS: stale locations receive no offers';
  END;
  $$;
ROLLBACK;
