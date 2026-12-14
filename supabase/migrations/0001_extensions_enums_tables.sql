-- ============================================================================
-- Migration 0001: Extensions, Enums, Core Tables, and Indexes
-- BioGrid MVP (Postgres + PostGIS on Supabase, us-west-2 Oregon)
--
-- Scope: Schema definition only.
--   - RLS, grants, helper functions, and privacy views: 0002_rls_helpers_grants_policies.sql
--   - Location retention trigger and purge function:    0003_location_retention.sql
--   - Dispatch workflow RPCs (accept, escalate, expire): deferred to next step.
--
-- Privacy note (GAP-021):
--   No emails, phone numbers, ID numbers, or personal home addresses are stored
--   in public tables. Profiles store only display_name and operational state.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Extensions
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS extensions;

CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA extensions;

-- ----------------------------------------------------------------------------
-- 2. Domain Enums
-- ----------------------------------------------------------------------------
CREATE TYPE public.user_role AS ENUM (
  'kitchen',
  'recycler',
  'plant',
  'distributor',
  'admin'
);

CREATE TYPE public.fill_level AS ENUM (
  'empty',
  'p50',
  'p75',
  'p80_90'
);

CREATE TYPE public.request_status AS ENUM (
  'pending_offer',
  'accepted',
  'collected',
  'expired',
  'rejected_contaminated',
  'cancelled'
);

CREATE TYPE public.offer_status AS ENUM (
  'offered',
  'accepted',
  'declined',
  'expired'
);

CREATE TYPE public.batch_status AS ENUM (
  'in_transit',
  'arrived',
  'weighed',
  'fed_to_digester',
  'disputed_contaminated'
);

-- ----------------------------------------------------------------------------
-- 3. Core Tables
-- ----------------------------------------------------------------------------

-- Operational entities (commercial kitchens, campus cafeterias, plants, etc.).
CREATE TABLE public.organizations (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name       text NOT NULL,
  kind       text NOT NULL CHECK (
    kind IN ('kitchen', 'plant', 'recycler_assoc', 'distributor', 'admin')
  ),
  zone_label text,
  location   extensions.geography(Point, 4326),
  created_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.organizations IS
  'Operational organizations (kitchens, processing plant, associations). No personal PII.';
COMMENT ON COLUMN public.organizations.zone_label IS
  'Coarse neighborhood or campus zone label shown to recyclers before acceptance (GAP-021).';

-- User profiles linked 1:1 to Supabase Auth users.
-- Intentionally excludes email, phone, and personal contact fields.
CREATE TABLE public.profiles (
  id           uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  org_id       uuid REFERENCES public.organizations(id) ON DELETE SET NULL,
  role         public.user_role NOT NULL,
  display_name text NOT NULL,
  on_shift     boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.profiles IS
  'Minimal operational user profiles linked to auth.users. Contains no PII beyond display_name.';

-- Exclusive green organic waste bins owned by kitchen organizations.
CREATE TABLE public.bins (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id          uuid NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  label           text NOT NULL,
  qr_code         text NOT NULL UNIQUE,
  fill_level      public.fill_level NOT NULL DEFAULT 'empty',
  clean_confirmed boolean NOT NULL DEFAULT false,
  location        extensions.geography(Point, 4326),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.bins IS
  'Organic waste containers with unique QR codes and tiered fill status (Stages 1-2).';
COMMENT ON COLUMN public.bins.location IS
  'Site geography used server-side for proximity ranking; never exposed raw in recycler browse views.';

-- Pickup requests created when a bin reaches 80-90% and passes one-tap clean check.
CREATE TABLE public.pickup_requests (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  bin_id      uuid NOT NULL REFERENCES public.bins(id) ON DELETE RESTRICT,
  status      public.request_status NOT NULL DEFAULT 'pending_offer',
  created_by  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  accepted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.pickup_requests IS
  'Waste pickup requests linked to a bin (Stage 3 lifecycle).';

-- Sequential proximity-ranked offers sent to candidate recyclers with server-authoritative deadlines.
CREATE TABLE public.pickup_offers (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id        uuid NOT NULL REFERENCES public.pickup_requests(id) ON DELETE CASCADE,
  recycler_id       uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  rank              integer NOT NULL CHECK (rank >= 1),
  approx_distance_m integer CHECK (approx_distance_m IS NULL OR approx_distance_m >= 0),
  offered_at        timestamptz NOT NULL DEFAULT now(),
  expires_at        timestamptz NOT NULL,
  status            public.offer_status NOT NULL DEFAULT 'offered',
  CONSTRAINT pickup_offers_expires_after_offered CHECK (expires_at > offered_at),
  CONSTRAINT pickup_offers_unique_request_recycler UNIQUE (request_id, recycler_id),
  CONSTRAINT pickup_offers_unique_request_rank UNIQUE (request_id, rank)
);

COMMENT ON TABLE public.pickup_offers IS
  'Timed pickup offers per request. Server enforces expires_at (ADR-0001).';
COMMENT ON COLUMN public.pickup_offers.approx_distance_m IS
  'Rounded approximate distance in meters computed at dispatch time; avoids exposing exact coordinates (GAP-021).';

-- Traceable waste batches created on QR pickup scan and weighed on plant arrival (Stages 4-6).
CREATE TABLE public.batches (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id   uuid NOT NULL UNIQUE REFERENCES public.pickup_requests(id) ON DELETE RESTRICT,
  qr_code      text NOT NULL,
  picked_up_at timestamptz NOT NULL DEFAULT now(),
  arrived_at   timestamptz,
  weight_kg    numeric(8, 2) CHECK (weight_kg IS NULL OR weight_kg > 0),
  tare_kg      numeric(8, 2) CHECK (tare_kg IS NULL OR tare_kg >= 0),
  status       public.batch_status NOT NULL DEFAULT 'in_transit',
  updated_at   timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.batches IS
  'QR chain-of-custody batches from pickup scan through centralized plant weighing (Stages 4-6).';
COMMENT ON COLUMN public.batches.tare_kg IS
  'Nullable empty-bin tare weight (GAP-010; formal tare registry planned for Pilot).';

-- Ephemeral live location for on-shift recyclers only (GAP-021).
CREATE TABLE public.recycler_locations (
  user_id    uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  location   extensions.geography(Point, 4326) NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.recycler_locations IS
  'Current location for on-shift recyclers only. Deleted on shift end and purged after 24 h (GAP-021).';

-- Append-only event log for end-to-end traceability and response-time metrics (GAP-024).
CREATE TABLE public.events (
  id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  entity    text NOT NULL CHECK (
    entity IN ('bin', 'pickup_request', 'pickup_offer', 'batch')
  ),
  entity_id uuid NOT NULL,
  type      text NOT NULL,
  actor_id  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  at        timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.events IS
  'Immutable audit trail for batch traceability and field-test response-time measurement (GAP-024).';

-- ----------------------------------------------------------------------------
-- 4. Indexes
-- ----------------------------------------------------------------------------
CREATE INDEX idx_organizations_location
  ON public.organizations USING GIST (location);

CREATE INDEX idx_profiles_org_id
  ON public.profiles (org_id);

CREATE INDEX idx_profiles_role_on_shift
  ON public.profiles (role, on_shift);

CREATE INDEX idx_bins_org_id
  ON public.bins (org_id);

CREATE INDEX idx_bins_location
  ON public.bins USING GIST (location);

CREATE INDEX idx_pickup_requests_bin_status
  ON public.pickup_requests (bin_id, status);

-- Enforce at most one active pickup request per bin at any time.
CREATE UNIQUE INDEX idx_pickup_requests_one_active_per_bin
  ON public.pickup_requests (bin_id)
  WHERE status IN ('pending_offer', 'accepted');

CREATE INDEX idx_pickup_requests_accepted_by
  ON public.pickup_requests (accepted_by)
  WHERE accepted_by IS NOT NULL;

CREATE INDEX idx_pickup_offers_recycler_status
  ON public.pickup_offers (recycler_id, status);

CREATE INDEX idx_pickup_offers_active_expiry
  ON public.pickup_offers (expires_at)
  WHERE status = 'offered';

CREATE INDEX idx_batches_status
  ON public.batches (status);

CREATE INDEX idx_recycler_locations_geo
  ON public.recycler_locations USING GIST (location);

CREATE INDEX idx_recycler_locations_updated_at
  ON public.recycler_locations (updated_at);

CREATE INDEX idx_events_entity_lookup
  ON public.events (entity, entity_id, at DESC);
