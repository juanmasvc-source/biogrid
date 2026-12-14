-- ============================================================================
-- FAKE DATA — Local Development Seed Only (BioGrid MVP)
--
-- WARNING:
--   - Every organization, bin, QR code, and coordinate below is FAKE DATA.
--   - Coordinates are placed near Null Island (0.0, 0.0 in the Atlantic Ocean),
--     NOT in Quito, Ecuador. Never add real kitchen addresses, real people,
--     emails, phone numbers, or real GPS coordinates to this file.
--   - Profiles depend on auth.users(id); create test accounts via Supabase Auth
--     in a local/dev project and link them manually using obviously fake names.
-- ============================================================================

INSERT INTO public.organizations (id, name, kind, zone_label, location)
VALUES
  (
    '11111111-1111-4111-8111-111111111101',
    'FAKE DATA - Demo Kitchen Alpha',
    'kitchen',
    'FAKE DATA - Zone North',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0010 0.0010)')
  ),
  (
    '11111111-1111-4111-8111-111111111102',
    'FAKE DATA - Demo Kitchen Beta',
    'kitchen',
    'FAKE DATA - Zone Central',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0020)')
  ),
  (
    '11111111-1111-4111-8111-111111111103',
    'FAKE DATA - Demo Biogas Plant',
    'plant',
    'FAKE DATA - Zone Industrial',
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0080 0.0050)')
  )
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.bins (id, org_id, label, qr_code, fill_level, clean_confirmed, location)
VALUES
  (
    '22222222-2222-4222-8222-222222222201',
    '11111111-1111-4111-8111-111111111101',
    'FAKE DATA - Bin Alpha 01',
    'FAKE-BIOGRID-BIN-001',
    'p50',
    false,
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0010 0.0010)')
  ),
  (
    '22222222-2222-4222-8222-222222222202',
    '11111111-1111-4111-8111-111111111102',
    'FAKE DATA - Bin Beta 01',
    'FAKE-BIOGRID-BIN-002',
    'p75',
    false,
    extensions.ST_GeogFromText('SRID=4326;POINT(0.0040 0.0020)')
  )
ON CONFLICT (id) DO NOTHING;

-- Example FAKE DATA profile linkage (commented out because auth.users IDs are
-- generated per local/dev Auth instance; replace UUIDs with local test user IDs):
--
-- INSERT INTO public.profiles (id, org_id, role, display_name, on_shift) VALUES
--   ('<local-test-kitchen-uid>',  '11111111-1111-4111-8111-111111111101', 'kitchen',  'FAKE DATA - Kitchen User 1', false),
--   ('<local-test-recycler-uid>', NULL,                                   'recycler', 'FAKE DATA - Recycler User 1', false),
--   ('<local-test-plant-uid>',    '11111111-1111-4111-8111-111111111103', 'plant',    'FAKE DATA - Plant Operator 1', false),
--   ('<local-test-admin-uid>',    NULL,                                   'admin',    'FAKE DATA - Admin Auditor', false);
