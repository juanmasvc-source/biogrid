-- ============================================================================
-- BioGrid RLS Verification Checks (Manual Execution Only — DO NOT run in CI)
--
-- Purpose:
--   Verify Row Level Security (RLS) and explicit privilege boundaries after
--   applying migrations 0001–0003 and loading FAKE DATA seed + test profiles.
--
-- IMPORTANT:
--   If the test users/profiles do not exist in auth.users and public.profiles,
--   the 0-row negative checks will pass vacuously without actually testing RLS.
--   Always verify the POSITIVE CONTROLS (CHECK 0) return 1 row first.
--
-- Prerequisites:
--   1. Migrations 0001, 0002, and 0003 applied to a dev/staging Supabase DB.
--   2. supabase/seed.sql loaded (FAKE DATA organizations & bins).
--   3. Local/dev test profiles created for the placeholder UUIDs below
--      (replace the UUIDs with your dev test auth.users IDs before running):
--        - Kitchen Alpha (org ...1101): 99999999-0000-4000-8000-000000000001
--        - Recycler 1 (on_shift=true):  99999999-0000-4000-8000-000000000002
--        - Recycler 2 (on_shift=true):  99999999-0000-4000-8000-000000000003
--        - Plant Operator (org ...1103):99999999-0000-4000-8000-000000000004
--        - Distributor (feature-flagged):99999999-0000-4000-8000-000000000005
--
-- Usage:
--   Run each BEGIN ... ROLLBACK block individually in psql or Supabase SQL Editor
--   (as postgres/service_role so SET LOCAL ROLE works). Every block rolls back
--   cleanly and leaves the database unchanged.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- CHECK 0 (POSITIVE CONTROLS): Verify test users exist and see their own data
-- Expected result: 1 row for each query below (if 0 rows, test users are missing)
-- ----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must return 1 row (Kitchen Alpha CAN see its own organization):
  SELECT id, name
  FROM public.organizations
  WHERE id = '11111111-1111-4111-8111-111111111101';

  -- Must return 1 row (Kitchen Alpha CAN see its own bin):
  SELECT id, label
  FROM public.bins
  WHERE id = '22222222-2222-4222-8222-222222222201';
ROLLBACK;

BEGIN;
  -- Seed a FAKE DATA location for Recycler 1 (Null Island, rolled back at end):
  INSERT INTO public.recycler_locations (user_id, location)
  VALUES (
    '99999999-0000-4000-8000-000000000002',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)')
  )
  ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  -- Must return 1 row (Recycler 1 CAN see their own location):
  SELECT user_id, updated_at
  FROM public.recycler_locations
  WHERE user_id = '99999999-0000-4000-8000-000000000002';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 1: `anon` cannot read any table or view
-- Expected result: ERROR: permission denied for schema public (or table/view)
-- ----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE anon;
  SELECT * FROM public.organizations LIMIT 1;
ROLLBACK;

BEGIN;
  SET LOCAL ROLE anon;
  SELECT * FROM public.bins LIMIT 1;
ROLLBACK;

BEGIN;
  SET LOCAL ROLE anon;
  SELECT * FROM public.recycler_nearby_bins LIMIT 1;
ROLLBACK;

BEGIN;
  SET LOCAL ROLE anon;
  SELECT * FROM public.events LIMIT 1;
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 2: `kitchen` (Org Alpha) cannot see another organization (Org Beta)
--          or its bins
-- Expected result: 0 rows for both queries
-- ----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must return 0 rows (Org Beta belongs to another organization):
  SELECT id, name
  FROM public.organizations
  WHERE id = '11111111-1111-4111-8111-111111111102';

  -- Must return 0 rows (Bin Beta 01 belongs to Org Beta):
  SELECT id, label
  FROM public.bins
  WHERE id = '22222222-2222-4222-8222-222222222202';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 3: `kitchen` cannot set pickup_requests.status = 'collected'
--          (only pending_offer -> cancelled is allowed)
-- Expected result: ERROR: new row violates row-level security policy for table "pickup_requests"
-- ----------------------------------------------------------------------------
BEGIN;
  -- Setup as table owner before switching role (rolled back at end):
  UPDATE public.bins
  SET fill_level = 'p80_90', clean_confirmed = true
  WHERE id = '22222222-2222-4222-8222-222222222201';

  INSERT INTO public.pickup_requests (id, bin_id, status, created_by)
  VALUES (
    '33333333-3333-4333-8333-333333333301',
    '22222222-2222-4222-8222-222222222201',
    'pending_offer',
    '99999999-0000-4000-8000-000000000001'
  );

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must FAIL with RLS WITH CHECK violation (only status = 'cancelled' is permitted):
  UPDATE public.pickup_requests
  SET status = 'collected', updated_at = now()
  WHERE id = '33333333-3333-4333-8333-333333333301';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 4: `kitchen` cannot create a pickup_request when bin is not ready
--          (fill_level <> 'p80_90' or clean_confirmed = false)
-- Expected result: ERROR: new row violates row-level security policy for table "pickup_requests"
-- ----------------------------------------------------------------------------
BEGIN;
  UPDATE public.bins
  SET fill_level = 'p50', clean_confirmed = false
  WHERE id = '22222222-2222-4222-8222-222222222201';

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must FAIL with RLS WITH CHECK violation (status defaults to 'pending_offer'):
  INSERT INTO public.pickup_requests (bin_id, created_by)
  VALUES (
    '22222222-2222-4222-8222-222222222201',
    '99999999-0000-4000-8000-000000000001'
  );
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 5: `recycler` cannot read `public.bins` directly (must use view)
--          and cannot read another recycler's `public.recycler_locations`
-- Expected result: 0 rows for both queries
-- ----------------------------------------------------------------------------
BEGIN;
  -- Seed a FAKE DATA location for Recycler 2 (Null Island):
  INSERT INTO public.recycler_locations (user_id, location)
  VALUES (
    '99999999-0000-4000-8000-000000000003',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)')
  )
  ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000002', true);

  -- Must return 0 rows (recycler has no direct SELECT policy on public.bins):
  SELECT id, qr_code, location
  FROM public.bins;

  -- Must return 0 rows (Recycler 1 must never see Recycler 2's coordinates):
  SELECT user_id, location
  FROM public.recycler_locations
  WHERE user_id = '99999999-0000-4000-8000-000000000003';
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 6: `events` cannot be inserted from any authenticated client
-- Expected result: ERROR: permission denied for table events
-- ----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must FAIL with permission denied (only server functions/triggers insert events):
  INSERT INTO public.events (entity, entity_id, type, actor_id, at)
  VALUES (
    'bin',
    '22222222-2222-4222-8222-222222222201',
    'forged_client_event',
    '99999999-0000-4000-8000-000000000001',
    '2020-01-01T00:00:00Z'
  );
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 7: `kitchen` cannot read `public.recycler_locations` (GAP-021)
-- Expected result: 0 rows
-- ----------------------------------------------------------------------------
BEGIN;
  INSERT INTO public.recycler_locations (user_id, location)
  VALUES (
    '99999999-0000-4000-8000-000000000002',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)')
  )
  ON CONFLICT (user_id) DO UPDATE SET location = EXCLUDED.location;

  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000001', true);

  -- Must return 0 rows (kitchen has zero SELECT policies on recycler_locations):
  SELECT user_id, location
  FROM public.recycler_locations;
ROLLBACK;

-- ----------------------------------------------------------------------------
-- CHECK 8: `distributor` (feature-flagged, GAP-005) sees 0 rows on operational tables
-- Expected result:
--   - public.batches: 0 rows
--   - public.profiles: 0 rows under current 0002 (profiles_self_select excludes
--     distributor); note that if a self-profile policy includes distributor,
--     public.profiles would return 1 row for self while operational tables stay 0 rows.
-- ----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claim.sub', '99999999-0000-4000-8000-000000000005', true);

  SELECT * FROM public.profiles;
  SELECT * FROM public.batches;
ROLLBACK;
