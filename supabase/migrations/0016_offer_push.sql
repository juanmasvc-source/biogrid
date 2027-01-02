-- ============================================================================
-- Migration 0016: Push Notifications of Offers, and a 60-Second Offer
-- BioGrid MVP (GAP-021, GAP-025; ADR-0008, ADR-0003)
--
-- STATUS: Drafted. NOT applied anywhere. Requires 0001-0004, 0006, 0010-0015.
-- Apply to biogrid-dev first, run supabase/tests/run_all_checks.sql, and apply
-- to production only if every check passes. Earlier app versions keep working
-- after it is applied. Nothing is sent until the two Vault secrets of section 4
-- exist and a phone has registered (docs/DEPLOY.md, section 9).
--
--   A) offer_window(): 30 -> 60 seconds, for offers created from now on.
--   B) push_devices: the phone of each login session of a recycler, as the
--      Firebase installation ID. Deleted with its session by a foreign key.
--   C) A new offer, and an offer closed before its deadline, queue a request to
--      the Edge Function offer-push with the offer id and nothing else.
--   D) offer_push_targets() and forget_push_device(), for that function only.
--
-- SECRETS: none here. The function's URL and the shared secret are in Vault.
--
-- DISPATCH NEVER DEPENDS ON THIS: pg_net only writes to a queue, and sends after
-- the commit, so a rolled-back offer is never announced. Any error while queueing
-- is swallowed. The trigger takes no locks on BioGrid's tables.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Requirements. pg_net keeps its objects in its own schema, "net".
-- ----------------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

DO $check$
BEGIN
  IF to_regclass('vault.decrypted_secrets') IS NULL THEN
    RAISE EXCEPTION 'STOP: Supabase Vault is not enabled. Enable it in Integrations > Vault and run this again.';
  END IF;
  IF NOT has_table_privilege('auth.sessions', 'REFERENCES') THEN
    RAISE EXCEPTION 'STOP: % cannot reference auth.sessions, so devices could not be deleted on sign-out.', current_user;
  END IF;
END;
$check$;

-- ----------------------------------------------------------------------------
-- 2. An offer lasts 60 seconds (replaces the 0004 function; grants stay)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.offer_window()
RETURNS interval
LANGUAGE sql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT interval '60 seconds';
$$;

COMMENT ON FUNCTION public.offer_window() IS
  'Single-source acceptance window duration (60 s) for pickup offers.';

-- ----------------------------------------------------------------------------
-- 3. Devices: no client role can read or write the table
-- ----------------------------------------------------------------------------
CREATE TABLE public.push_devices (
  installation_id text PRIMARY KEY CHECK (installation_id ~ '^[A-Za-z0-9_-]{10,200}$'),
  user_id         uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- Signing out deletes the session, and with it this row.
  session_id      uuid NOT NULL UNIQUE REFERENCES auth.sessions(id) ON DELETE CASCADE,
  registered_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_push_devices_user ON public.push_devices (user_id);

COMMENT ON TABLE public.push_devices IS
  'Firebase installation ID of the phone of one recycler login session, to notify offers. Deleted when the session ends or FCM rejects it.';

ALTER TABLE public.push_devices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.push_devices FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.register_push_device(p_installation_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_session   uuid := public.current_session_id()::uuid;
BEGIN
  IF v_caller_id IS NULL OR public.current_user_role() IS DISTINCT FROM 'recycler' THEN
    RAISE EXCEPTION 'permission denied: recycler role required'
      USING ERRCODE = '42501';
  END IF;

  IF v_session IS NULL
    OR (p_installation_id ~ '^[A-Za-z0-9_-]{10,200}$') IS NOT TRUE
    OR NOT EXISTS (
      SELECT 1 FROM auth.sessions AS s
      WHERE s.id = v_session AND s.user_id = v_caller_id
    )
  THEN
    RETURN false;
  END IF;

  -- Firebase gave this phone another ID.
  DELETE FROM public.push_devices
  WHERE session_id = v_session
    AND installation_id <> p_installation_id;

  -- The phone may have belonged to somebody else's session.
  INSERT INTO public.push_devices (installation_id, user_id, session_id)
  VALUES (p_installation_id, v_caller_id, v_session)
  ON CONFLICT (installation_id) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      session_id = EXCLUDED.session_id,
      registered_at = EXCLUDED.registered_at;

  RETURN true;
END;
$$;

COMMENT ON FUNCTION public.register_push_device(text) IS
  'Links a phone to the calling recycler''s login session, taking it from any earlier one. False when the ID or the session is not valid.';

-- ----------------------------------------------------------------------------
-- 4. Queue a request when an offer opens, or closes before its deadline
--    Vault secrets, by name:
--      offer_push_url     full https address of the Edge Function
--      offer_push_secret  the same value as the function's PUSH_SHARED_SECRET
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_fn_pickup_offers_push()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_url    text;
  v_secret text;
BEGIN
  -- At its deadline the phone removes the notification by itself.
  IF TG_OP = 'UPDATE' AND NEW.expires_at <= clock_timestamp() THEN
    RETURN NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.push_devices AS d WHERE d.user_id = NEW.recycler_id
  ) THEN
    RETURN NULL;
  END IF;

  SELECT
    max(s.decrypted_secret) FILTER (WHERE s.name = 'offer_push_url'),
    max(s.decrypted_secret) FILTER (WHERE s.name = 'offer_push_secret')
  INTO v_url, v_secret
  FROM vault.decrypted_secrets AS s
  WHERE s.name IN ('offer_push_url', 'offer_push_secret');

  -- The secret must never travel without encryption.
  IF v_secret IS NULL OR (v_url LIKE 'https://%') IS NOT TRUE THEN
    RETURN NULL;
  END IF;

  PERFORM net.http_post(
    url := v_url,
    body := jsonb_build_object('offer_id', NEW.id),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-push-secret', v_secret
    ),
    timeout_milliseconds := 15000
  );
  RETURN NULL;
EXCEPTION
  -- An offer matters more than its notification. Only the code is logged: the
  -- message could quote the URL or the secret.
  WHEN OTHERS THEN
    RAISE WARNING 'offer push not queued (%)', SQLSTATE;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_pickup_offers_push_opened
  AFTER INSERT ON public.pickup_offers
  FOR EACH ROW
  WHEN (NEW.status = 'offered')
  EXECUTE FUNCTION public.trg_fn_pickup_offers_push();

CREATE TRIGGER trg_pickup_offers_push_closed
  AFTER UPDATE OF status ON public.pickup_offers
  FOR EACH ROW
  WHEN (OLD.status = 'offered' AND NEW.status <> 'offered')
  EXECUTE FUNCTION public.trg_fn_pickup_offers_push();

-- ----------------------------------------------------------------------------
-- 5. What the Edge Function asks (service_role only)
-- ----------------------------------------------------------------------------
-- An open offer goes to the session that holds the shift (to all of them when
-- the shift was turned on from the SQL Editor: 0014). A closed one goes to every
-- phone of the recycler, so that none keeps the notification.
CREATE OR REPLACE FUNCTION public.offer_push_targets(p_offer_id uuid)
RETURNS TABLE (
  installation_id text,
  seconds_left    integer
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT d.installation_id, o.seconds_left
  FROM (
    SELECT
      po.recycler_id,
      CASE
        WHEN po.status = 'offered'
          THEN GREATEST(0, floor(extract(epoch FROM po.expires_at - clock_timestamp())))::integer
        ELSE 0
      END AS seconds_left
    FROM public.pickup_offers AS po
    WHERE po.id = p_offer_id
  ) AS o
  JOIN public.profiles AS p
    ON p.id = o.recycler_id
  JOIN public.push_devices AS d
    ON d.user_id = o.recycler_id
  JOIN auth.sessions AS s
    ON s.id = d.session_id
  WHERE (s.not_after IS NULL OR s.not_after > now())
    AND (
      o.seconds_left = 0
      OR (
        p.on_shift
        AND (p.shift_session_id IS NULL OR p.shift_session_id = d.session_id::text)
      )
    );
$$;

COMMENT ON FUNCTION public.offer_push_targets(uuid) IS
  'For the Edge Function offer-push: phones to tell about an offer, and its whole seconds left; 0 means that it is over.';

CREATE OR REPLACE FUNCTION public.forget_push_device(p_installation_id text)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  DELETE FROM public.push_devices WHERE installation_id = p_installation_id;
$$;

COMMENT ON FUNCTION public.forget_push_device(text) IS
  'For the Edge Function offer-push: deletes a phone that FCM no longer accepts.';

-- ----------------------------------------------------------------------------
-- 6. Grants
-- ----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.register_push_device(text) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.trg_fn_pickup_offers_push() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.offer_push_targets(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.forget_push_device(text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.register_push_device(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.offer_push_targets(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.forget_push_device(text) TO service_role;
