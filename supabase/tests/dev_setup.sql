-- ============================================================================
-- SOLO PARA biogrid-dev. NUNCA EJECUTAR EN EL PROYECTO biogrid DE PRODUCCIÓN
-- ============================================================================
-- BioGrid test fixtures: 5 FAKE auth users and their public.profiles rows,
-- using the fixed UUIDs that the SQL test scripts expect.
--
-- Prerequisites: migrations 0001-0004 and supabase/seed.sql.
--
-- The users have no password and an @example.invalid address: they cannot log
-- in. Recyclers and the distributor have org_id = NULL because seed.sql has no
-- organization of their kind. Idempotent: safe to run again.
-- ============================================================================

-- One DO block, so the safety guard and the inserts are a single atomic unit.
DO $setup$
DECLARE
  v_jobs integer := 0;
BEGIN
  -- Safety net: refuse to run on a project that looks like production.
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE $q$SELECT count(*) FROM cron.job WHERE jobname LIKE 'biogrid-%'$q$
    INTO v_jobs;
  END IF;

  IF v_jobs > 0 THEN
    RAISE EXCEPTION 'STOP: BioGrid cron jobs found (0005 applied). This looks like production; biogrid-dev must not have 0005.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM auth.users
    WHERE email IS NULL OR email NOT LIKE '%@example.invalid'
  ) THEN
    RAISE EXCEPTION 'STOP: this project has users that are not @example.invalid test users. Run this only on biogrid-dev.';
  END IF;

  INSERT INTO auth.users (id, aud, role, email)
  VALUES
    ('99999999-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'fake-kitchen-alpha@example.invalid'),
    ('99999999-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'fake-recycler-1@example.invalid'),
    ('99999999-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'fake-recycler-2@example.invalid'),
    ('99999999-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'fake-plant@example.invalid'),
    ('99999999-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'fake-distributor@example.invalid')
  ON CONFLICT DO NOTHING;

  INSERT INTO public.profiles (id, org_id, role, display_name, on_shift)
  VALUES
    ('99999999-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111101', 'kitchen',     'FAKE DATA - Kitchen Alpha User', false),
    ('99999999-0000-4000-8000-000000000002', NULL,                                   'recycler',    'FAKE DATA - Recycler 1',         true),
    ('99999999-0000-4000-8000-000000000003', NULL,                                   'recycler',    'FAKE DATA - Recycler 2',         true),
    ('99999999-0000-4000-8000-000000000004', '11111111-1111-4111-8111-111111111103', 'plant',       'FAKE DATA - Plant Operator',     false),
    ('99999999-0000-4000-8000-000000000005', NULL,                                   'distributor', 'FAKE DATA - Distributor',        false)
  ON CONFLICT DO NOTHING;
END;
$setup$;

-- Confirmation: expected 5 rows.
SELECT p.role, p.display_name, p.on_shift, p.org_id
FROM public.profiles AS p
WHERE p.id::text LIKE '99999999-0000-4000-8000-%'
ORDER BY p.id;
