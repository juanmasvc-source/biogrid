-- ============================================================================
-- SOLO PARA biogrid-dev. NUNCA EJECUTAR EN EL PROYECTO biogrid DE PRODUCCIÓN
-- ============================================================================
-- Profiles for the 3 FAKE users that log in to the app during development.
--
-- BEFORE running this file, create these users in the biogrid-dev dashboard
-- (Authentication -> Users -> Add user, with "Auto Confirm User" checked) and
-- a password of your choice. Never write the passwords in this repository:
--   kitchen.dev@example.invalid
--   recycler.dev@example.invalid
--   plant.dev@example.invalid
--
-- Prerequisites: migrations 0001-0004 and 0006, and supabase/seed.sql.
-- Safe to run again: existing profiles are left unchanged.
-- ============================================================================

DO $users$
DECLARE
  v_jobs integer := 0;
  v_user record;
  v_id   uuid;
BEGIN
  -- Safety net: refuse to run on a project that looks like production.
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE $q$SELECT count(*) FROM cron.job WHERE jobname LIKE 'biogrid-%'$q$
    INTO v_jobs;
  END IF;

  IF v_jobs > 0 THEN
    RAISE EXCEPTION 'STOP: BioGrid cron jobs found. This looks like production; run this only on biogrid-dev.';
  END IF;

  FOR v_user IN
    SELECT *
    FROM (VALUES
      ('kitchen.dev@example.invalid',  'kitchen',  '11111111-1111-4111-8111-111111111101', 'FAKE DATA - Dev Kitchen',  false),
      ('recycler.dev@example.invalid', 'recycler', NULL,                                   'FAKE DATA - Dev Recycler', true),
      ('plant.dev@example.invalid',    'plant',    '11111111-1111-4111-8111-111111111103', 'FAKE DATA - Dev Plant',    false)
    ) AS t (email, role, org_id, display_name, on_shift)
  LOOP
    SELECT u.id INTO v_id FROM auth.users AS u WHERE u.email = v_user.email;

    IF v_id IS NULL THEN
      RAISE NOTICE 'MISSING USER: create % in Authentication (Auto Confirm User) and run this file again.', v_user.email;
      CONTINUE;
    END IF;

    INSERT INTO public.profiles (id, org_id, role, display_name, on_shift)
    VALUES (
      v_id,
      v_user.org_id::uuid,
      v_user.role::public.user_role,
      v_user.display_name,
      v_user.on_shift
    )
    ON CONFLICT DO NOTHING;
  END LOOP;
END;
$users$;

-- ----------------------------------------------------------------------------
-- OPTIONAL: a pickup request expires at once ("Sin recicladora disponible")
-- when no on-shift recycler has a recent location. To see "Buscando
-- recicladora" and try the cancel button, run this block just before
-- requesting a pickup (the location is valid for 3 minutes after 0011; FAKE coordinates
-- near Null Island, next to Bin Alpha):
--
-- INSERT INTO public.recycler_locations (user_id, location, updated_at)
-- SELECT u.id, extensions.ST_GeogFromText('SRID=4326;POINT(0.0020 0.0020)'), now()
-- FROM auth.users AS u
-- WHERE u.email = 'recycler.dev@example.invalid'
-- ON CONFLICT (user_id) DO UPDATE
-- SET location = EXCLUDED.location, updated_at = EXCLUDED.updated_at;
-- ----------------------------------------------------------------------------

-- Confirmation (the SQL Editor may not show notices): expected 3 rows "OK".
SELECT
  e.email,
  CASE
    WHEN u.id IS NULL THEN 'MISSING USER: create it in Authentication and run again'
    WHEN p.id IS NULL THEN 'MISSING PROFILE'
    ELSE 'OK'
  END AS result,
  p.role,
  p.display_name,
  p.on_shift
FROM (VALUES
  ('kitchen.dev@example.invalid'),
  ('recycler.dev@example.invalid'),
  ('plant.dev@example.invalid')
) AS e (email)
LEFT JOIN auth.users AS u ON u.email = e.email
LEFT JOIN public.profiles AS p ON p.id = u.id;
