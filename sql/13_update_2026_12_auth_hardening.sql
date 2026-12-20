-- ============================================================================
--  13 · Update 2026-12 — admin creation, worker logins, storage URL, grants
-- ----------------------------------------------------------------------------
--  Run after 01..12 (already included in 00_FULL_INSTALL.sql).
--  Idempotent: safe to run more than once.
--
--  PARTIE A · Admin creation from the login page is allowed ONCE.
--      The "Créer un compte administrateur" button only shows while
--      admin_exists() is false. Until now the database itself did not enforce
--      it: anyone could still sign up with kind='admin' through the API and
--      become an administrator. Now the sign-up trigger and the RLS policy of
--      public.users only create an admin while no admin exists yet.
--
--  PARTIE B · Worker logins.
--      An admin creates a worker login with supabase.auth.signUp (kind='worker')
--      → the account lands in auth.users, then the app writes workers.auth_id.
--      The trigger also links the account to an existing worker row with the
--      same e-mail, as a safety net.
--
--  PARTIE C · Accounts can sign in immediately.
--      New accounts (admin and workers) are marked e-mail-confirmed when they
--      are created, so "Email not confirmed" can never block a login.
--      Still recommended: Authentication → Providers → Email → turn OFF
--      "Confirm email" (otherwise Supabase also tries to send an e-mail on each
--      sign-up and its shared SMTP is rate-limited).
--
--  PARTIE D · storage_url() points to the current project.
--
--  PARTIE E · Explicit API grants (RLS still decides row by row).
-- ============================================================================


-- ── PARTIE A + B · sign-up trigger ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
DECLARE
  v_kind TEXT := NEW.raw_user_meta_data ->> 'kind';
BEGIN
  IF v_kind = 'admin' THEN
    -- Serialise concurrent first sign-ups so only one admin can be created.
    PERFORM pg_advisory_xact_lock(hashtext('showroom_first_admin'));
    IF NOT EXISTS (SELECT 1 FROM public.users WHERE role = 'admin') THEN
      BEGIN
        INSERT INTO public.users (auth_id, full_name, username, email, role)
        VALUES (
          NEW.id,
          COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''),
          COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'username', ''), split_part(NEW.email, '@', 1)),
          NEW.email,
          'admin'
        )
        ON CONFLICT (auth_id) DO NOTHING;
      EXCEPTION WHEN unique_violation THEN
        -- username / email already used by another row: keep the email-based
        -- username unique by suffixing the auth id.
        INSERT INTO public.users (auth_id, full_name, username, email, role)
        VALUES (
          NEW.id,
          COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''),
          split_part(NEW.email, '@', 1) || '-' || left(NEW.id::text, 6),
          NEW.email,
          'admin'
        )
        ON CONFLICT DO NOTHING;
      END;
    END IF;

  ELSIF v_kind = 'worker' THEN
    -- Link to a worker row created beforehand with the same e-mail, if any.
    UPDATE public.workers
       SET auth_id = NEW.id,
           account_enabled = true
     WHERE auth_id IS NULL
       AND email IS NOT NULL
       AND lower(email) = lower(NEW.email);
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- The client also upserts its own admin row after sign-up (backup of the
-- trigger). Allow it only while no admin exists, or for the admin itself.
DROP POLICY IF EXISTS "users self insert" ON public.users;
CREATE POLICY "users self insert" ON public.users
  FOR INSERT WITH CHECK (
    auth.uid() = auth_id
    AND (NOT public.admin_exists() OR public.is_admin())
  );

-- A user may edit his own profile but never change his role.
DROP POLICY IF EXISTS "users self update" ON public.users;
CREATE POLICY "users self update" ON public.users
  FOR UPDATE USING (auth.uid() = auth_id)
  WITH CHECK (auth.uid() = auth_id AND role = 'admin' AND public.is_admin());


-- ── PARTIE C · auto-confirm e-mails ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.auto_confirm_user_email()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $fn$
BEGIN
  IF NEW.email_confirmed_at IS NULL THEN
    NEW.email_confirmed_at := NOW();
  END IF;
  RETURN NEW;
END;
$fn$;

DROP TRIGGER IF EXISTS on_auth_user_autoconfirm ON auth.users;
CREATE TRIGGER on_auth_user_autoconfirm
  BEFORE INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.auto_confirm_user_email();

-- Accounts created before this file (still unconfirmed) can sign in too.
UPDATE auth.users SET email_confirmed_at = NOW() WHERE email_confirmed_at IS NULL;


-- ── PARTIE D · public URL helper ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.storage_url(bucket TEXT, path TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $fn$
  SELECT 'https://gnxqbuvhzdsptebpygou.supabase.co/storage/v1/object/public/'
         || bucket || '/' || path;
$fn$;


-- ── PARTIE E · API grants ───────────────────────────────────────────────────
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES    IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT                  ON ALL SEQUENCES IN SCHEMA public TO authenticated;

-- Public website + login page (anonymous visitors)
GRANT SELECT ON public.settings, public.cars, public.car_documents,
                public.car_colors, public.car_years, public.special_offers TO anon;
GRANT INSERT ON public.website_reservations TO anon;
GRANT USAGE, SELECT ON SEQUENCE public.website_reservations_id_seq TO anon;

-- Views are never readable anonymously
REVOKE ALL ON public.v_cars_full           FROM anon;
REVOKE ALL ON public.v_pending_settlements FROM anon;
REVOKE ALL ON public.v_dashboard_kpis      FROM anon;

GRANT EXECUTE ON FUNCTION public.admin_exists() TO anon, authenticated;

-- ============================================================================
-- END OF MIGRATION 13
-- ============================================================================
