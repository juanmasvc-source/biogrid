-- ============================================================================
-- Migration 0002: Explicit Grants, Security-Definer Helpers, RLS Policies,
--                 and Privacy-Preserving Recycler View
-- BioGrid MVP (GAP-005, GAP-009, GAP-021, GAP-024; ADR-0002 Proposed)
--
-- Security baseline:
--   1. Automatic API grants are disabled in this Supabase project.
--   2. Zero privileges are granted to `anon` or `PUBLIC`.
--   3. Least-privilege grants are assigned explicitly to `authenticated` only.
--   4. Row Level Security (RLS) is enabled on EVERY public table.
--   5. `distributor` intentionally has NO policies (feature-flagged, GAP-005).
--   6. Dispatch mutations (accept, decline, escalate, expire) will run through
--      server-side RPCs / Edge Functions in a follow-up migration.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Revoke Default Public/Anon Access & Grant Minimal Authenticated Access
-- ----------------------------------------------------------------------------
REVOKE ALL ON SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, anon;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon;

GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA extensions TO authenticated;

-- Table-level grants for `authenticated` (row/role scope enforced by RLS below)
GRANT SELECT ON public.organizations TO authenticated;

-- Column-restricted UPDATE on profiles prevents self-escalation of role or org_id.
GRANT SELECT ON public.profiles TO authenticated;
GRANT UPDATE (display_name, on_shift, updated_at) ON public.profiles TO authenticated;

-- Bins are provisioned by the maintainer via SQL or service_role (GAP-011);
-- clients may only read and update fill status/confirmation columns.
GRANT SELECT ON public.bins TO authenticated;
GRANT UPDATE (fill_level, clean_confirmed, updated_at) ON public.bins TO authenticated;

-- Kitchen may create pickup_requests (bin_id, created_by only; status defaults to pending_offer)
-- and only cancel pending ones (status, updated_at).
GRANT SELECT ON public.pickup_requests TO authenticated;
GRANT INSERT (bin_id, created_by) ON public.pickup_requests TO authenticated;
GRANT UPDATE (status, updated_at) ON public.pickup_requests TO authenticated;

-- Direct table access to pickup_offers is read-only; dispatch RPCs will mutate offers.
GRANT SELECT ON public.pickup_offers TO authenticated;

-- Batches are created by a server-side function (QR validation + authoritative timestamps);
-- plant operators may only update reception/weighing columns.
GRANT SELECT ON public.batches TO authenticated;
GRANT UPDATE (arrived_at, weight_kg, tare_kg, status, updated_at) ON public.batches TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.recycler_locations TO authenticated;

-- Events are written exclusively by server-side functions/triggers so `at` cannot be forged.
GRANT SELECT ON public.events TO authenticated;

-- ----------------------------------------------------------------------------
-- 2. Security-Definer Helper Functions (Empty search_path)
-- ----------------------------------------------------------------------------
-- These helpers avoid recursive RLS lookups against public.profiles and pin
-- search_path = '' to prevent search-path injection.

CREATE OR REPLACE FUNCTION public.current_user_role()
RETURNS public.user_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p.role
  FROM public.profiles AS p
  WHERE p.id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.current_user_org_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p.org_id
  FROM public.profiles AS p
  WHERE p.id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.is_user_on_shift()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT COALESCE(
    (SELECT p.on_shift FROM public.profiles AS p WHERE p.id = auth.uid()),
    false
  );
$$;

REVOKE ALL ON FUNCTION public.current_user_role() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.current_user_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_user_on_shift() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.current_user_role() TO authenticated;
GRANT EXECUTE ON FUNCTION public.current_user_org_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_user_on_shift() TO authenticated;

-- ----------------------------------------------------------------------------
-- 3. Enable Row Level Security on ALL Public Tables
-- ----------------------------------------------------------------------------
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pickup_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pickup_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recycler_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;

-- ----------------------------------------------------------------------------
-- 4. RLS Policies by Table
-- ----------------------------------------------------------------------------

-- ==== organizations =========================================================
CREATE POLICY organizations_admin_select
  ON public.organizations
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

CREATE POLICY organizations_member_select
  ON public.organizations
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() IN ('kitchen', 'plant')
    AND id = public.current_user_org_id()
  );

-- ==== profiles ==============================================================
CREATE POLICY profiles_admin_select
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- Users can read their own profile (except distributor, which stays locked out).
CREATE POLICY profiles_self_select
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (
    id = auth.uid()
    AND public.current_user_role() <> 'distributor'
  );

-- Users can update only their own display_name and on_shift (enforced by column GRANT).
CREATE POLICY profiles_self_update
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (
    id = auth.uid()
    AND public.current_user_role() <> 'distributor'
  )
  WITH CHECK (
    id = auth.uid()
    AND public.current_user_role() <> 'distributor'
  );

-- ==== bins ==================================================================
CREATE POLICY bins_admin_select
  ON public.bins
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- Kitchen sees and updates fill status only for bins belonging to its organization.
-- No INSERT policy: bins are provisioned by the maintainer via SQL or service_role (GAP-011).
CREATE POLICY bins_kitchen_select
  ON public.bins
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND org_id = public.current_user_org_id()
  );

CREATE POLICY bins_kitchen_update
  ON public.bins
  FOR UPDATE
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND org_id = public.current_user_org_id()
  )
  WITH CHECK (
    public.current_user_role() = 'kitchen'
    AND org_id = public.current_user_org_id()
  );

-- Recycler has NO direct SELECT on public.bins (must use public.recycler_nearby_bins,
-- which hides exact coordinates, QR codes, and other recyclers; GAP-011, GAP-021).

-- Plant may read bins referenced by batches arriving at the plant (for QR/origin lookup).
CREATE POLICY bins_plant_arriving_select
  ON public.bins
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'plant'
    AND EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      JOIN public.batches AS b ON b.request_id = r.id
      WHERE r.bin_id = public.bins.id
    )
  );

-- ==== pickup_requests =======================================================
CREATE POLICY pickup_requests_admin_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- Kitchen sees, creates, and updates only pickup requests for its own organization's bins.
CREATE POLICY pickup_requests_kitchen_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND EXISTS (
      SELECT 1
      FROM public.bins AS b
      WHERE b.id = public.pickup_requests.bin_id
        AND b.org_id = public.current_user_org_id()
    )
  );

CREATE POLICY pickup_requests_kitchen_insert
  ON public.pickup_requests
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.current_user_role() = 'kitchen'
    AND created_by = auth.uid()
    AND status = 'pending_offer'
    AND accepted_by IS NULL
    AND EXISTS (
      SELECT 1
      FROM public.bins AS b
      WHERE b.id = public.pickup_requests.bin_id
        AND b.org_id = public.current_user_org_id()
        AND b.fill_level = 'p80_90'
        AND b.clean_confirmed = true
    )
  );

-- Kitchen may only cancel its own pending_offer requests (column grant limits to status, updated_at).
CREATE POLICY pickup_requests_kitchen_update
  ON public.pickup_requests
  FOR UPDATE
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND status = 'pending_offer'
    AND EXISTS (
      SELECT 1
      FROM public.bins AS b
      WHERE b.id = public.pickup_requests.bin_id
        AND b.org_id = public.current_user_org_id()
    )
  )
  WITH CHECK (
    public.current_user_role() = 'kitchen'
    AND status = 'cancelled'
    AND EXISTS (
      SELECT 1
      FROM public.bins AS b
      WHERE b.id = public.pickup_requests.bin_id
        AND b.org_id = public.current_user_org_id()
    )
  );

-- Recycler sees only pickup requests they have accepted or for which they hold an offer.
CREATE POLICY pickup_requests_recycler_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND (
      accepted_by = auth.uid()
      OR EXISTS (
        SELECT 1
        FROM public.pickup_offers AS o
        WHERE o.request_id = public.pickup_requests.id
          AND o.recycler_id = auth.uid()
      )
    )
  );

-- Plant sees pickup requests linked to batches.
CREATE POLICY pickup_requests_plant_select
  ON public.pickup_requests
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'plant'
    AND EXISTS (
      SELECT 1
      FROM public.batches AS b
      WHERE b.request_id = public.pickup_requests.id
    )
  );

-- ==== pickup_offers =========================================================
CREATE POLICY pickup_offers_admin_select
  ON public.pickup_offers
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- Recycler sees ONLY offers addressed directly to them (never other recyclers' offers).
CREATE POLICY pickup_offers_recycler_select
  ON public.pickup_offers
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND recycler_id = auth.uid()
  );

-- Kitchen sees only high-level offer status for its own bins AFTER acceptance
-- (no recycler coordinates exist in pickup_offers; only approx_distance_m).
CREATE POLICY pickup_offers_kitchen_accepted_select
  ON public.pickup_offers
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND status = 'accepted'
    AND EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      JOIN public.bins AS b ON b.id = r.bin_id
      WHERE r.id = public.pickup_offers.request_id
        AND b.org_id = public.current_user_org_id()
    )
  );

-- ==== batches ===============================================================
CREATE POLICY batches_admin_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- Plant views and updates arriving / received batches (weighing, feeding, disputes).
CREATE POLICY batches_plant_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'plant');

CREATE POLICY batches_plant_update
  ON public.batches
  FOR UPDATE
  TO authenticated
  USING (public.current_user_role() = 'plant')
  WITH CHECK (public.current_user_role() = 'plant');

-- Kitchen reads batches originating from its organization's bins (traceability).
CREATE POLICY batches_kitchen_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'kitchen'
    AND EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      JOIN public.bins AS b ON b.id = r.bin_id
      WHERE r.id = public.batches.request_id
        AND b.org_id = public.current_user_org_id()
    )
  );

-- Recycler reads batches ONLY for pickup requests they accepted.
-- No INSERT policy: batches are created by a server-side function that validates
-- the QR code and sets authoritative timestamps (next step).
CREATE POLICY batches_recycler_select
  ON public.batches
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND EXISTS (
      SELECT 1
      FROM public.pickup_requests AS r
      WHERE r.id = public.batches.request_id
        AND r.accepted_by = auth.uid()
    )
  );

-- ==== recycler_locations (GAP-021 strict location privacy) ==================
-- Admin may read for operational audit.
CREATE POLICY recycler_locations_admin_select
  ON public.recycler_locations
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

-- A recycler can read, write, and delete ONLY their own row, and can write
-- ONLY while profiles.on_shift = true.
-- No recycler ever sees another recycler's coordinates.
-- Kitchen has ZERO access to recycler_locations (never sees exact recycler coordinates).
CREATE POLICY recycler_locations_self_select
  ON public.recycler_locations
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND user_id = auth.uid()
  );

CREATE POLICY recycler_locations_self_insert
  ON public.recycler_locations
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.current_user_role() = 'recycler'
    AND user_id = auth.uid()
    AND public.is_user_on_shift() = true
  );

CREATE POLICY recycler_locations_self_update
  ON public.recycler_locations
  FOR UPDATE
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND user_id = auth.uid()
    AND public.is_user_on_shift() = true
  )
  WITH CHECK (
    public.current_user_role() = 'recycler'
    AND user_id = auth.uid()
    AND public.is_user_on_shift() = true
  );

CREATE POLICY recycler_locations_self_delete
  ON public.recycler_locations
  FOR DELETE
  TO authenticated
  USING (
    public.current_user_role() = 'recycler'
    AND user_id = auth.uid()
  );

-- ==== events (GAP-024 traceability & response-time metrics) =================
-- Read-only for authenticated clients: only server-side functions/triggers insert
-- events so timestamps (`at`) cannot be forged by clients.
CREATE POLICY events_admin_select
  ON public.events
  FOR SELECT
  TO authenticated
  USING (public.current_user_role() = 'admin');

CREATE POLICY events_self_select
  ON public.events
  FOR SELECT
  TO authenticated
  USING (
    public.current_user_role() IN ('kitchen', 'recycler', 'plant')
    AND actor_id = auth.uid()
  );

-- ==== distributor (GAP-005 feature-flagged) =================================
-- Intentionally NO policies for role = 'distributor'.
-- Default-deny RLS blocks all distributor access until Stage 8 regulatory
-- authorization is confirmed (GAP-005, GAP-015).

-- ----------------------------------------------------------------------------
-- 5. Privacy-Preserving View: Nearby Bins for On-Shift Recyclers
-- ----------------------------------------------------------------------------
-- Allows an on-shift recycler to view nearby bins and their fill percentages
-- for route planning WITHOUT exposing:
--   - exact bin/kitchen coordinates,
--   - bin QR codes (anti-spoofing, GAP-011),
--   - other recyclers' identities or locations (GAP-021).
--
-- Runs with view-owner privileges (default security_invoker = false) so the
-- recycler does not need direct SELECT on public.bins or public.organizations,
-- while explicitly gating rows on current_user_role(), is_user_on_shift(),
-- and rl.user_id = auth.uid().
CREATE OR REPLACE VIEW public.recycler_nearby_bins AS
SELECT
  b.id AS bin_id,
  o.name AS organization_name,
  o.zone_label,
  b.label AS bin_label,
  b.fill_level,
  b.clean_confirmed,
  (ROUND(extensions.ST_Distance(b.location, rl.location) / 100.0) * 100)::integer
    AS approx_distance_m,
  b.updated_at
FROM public.bins AS b
JOIN public.organizations AS o
  ON o.id = b.org_id
JOIN public.recycler_locations AS rl
  ON rl.user_id = auth.uid()
WHERE public.current_user_role() = 'recycler'
  AND public.is_user_on_shift() = true
  AND b.location IS NOT NULL
  AND extensions.ST_DWithin(b.location, rl.location, 5000);

COMMENT ON VIEW public.recycler_nearby_bins IS
  'Nearby bins (within 5 km) for on-shift recyclers. Exposes rounded distance (100 m steps) and coarse zone only; no exact coordinates, no QR codes, and no other recyclers (GAP-021).';

REVOKE ALL ON public.recycler_nearby_bins FROM PUBLIC, anon;
GRANT SELECT ON public.recycler_nearby_bins TO authenticated;
