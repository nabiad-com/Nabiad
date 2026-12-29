-- DISPOSABLE TEST ONLY. Never deploy or apply to a managed project.
-- Test whether restrictive company policies preserve mirror writes while denying
-- cross-company writes. Does not authorize posting RPCs or change production.
-- Match the current app's owned-session boundary without assigning a human role.
-- Prototype only; review all existing callers before proposing a real migration.
CREATE OR REPLACE FUNCTION public.is_tally_bridge() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tally_bridge_users b
      JOIN auth.users u ON u.id=b.user_id
      JOIN auth.sessions s ON s.user_id=b.user_id
     WHERE b.user_id=(SELECT auth.uid())
       AND s.id::text=(SELECT auth.jwt()->>'session_id')
       AND (s.not_after IS NULL OR s.not_after>now())
       AND (u.banned_until IS NULL OR u.banned_until<=now())
       AND COALESCE((SELECT auth.jwt()->>'is_anonymous'),'false')<>'true'
       AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=b.user_id)
  )
$$;
REVOKE ALL ON FUNCTION public.is_tally_bridge() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_tally_bridge() TO authenticated;

CREATE SCHEMA coo_bridge_fixture;
CREATE TABLE coo_bridge_fixture.company_access (
  user_id uuid NOT NULL REFERENCES public.tally_bridge_users(user_id) ON DELETE CASCADE,
  company text NOT NULL,
  PRIMARY KEY(user_id,company)
);
ALTER TABLE coo_bridge_fixture.company_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA coo_bridge_fixture FROM PUBLIC,anon,authenticated;
REVOKE ALL ON TABLE coo_bridge_fixture.company_access FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA coo_bridge_fixture TO authenticated;
CREATE FUNCTION coo_bridge_fixture.company_allowed(p_company text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM coo_bridge_fixture.company_access a
                 WHERE a.user_id=auth.uid() AND a.company=p_company)
$$;
REVOKE ALL ON FUNCTION coo_bridge_fixture.company_allowed(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION coo_bridge_fixture.company_allowed(text) TO authenticated;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock'] LOOP
    EXECUTE format('CREATE POLICY coo_fixture_bridge_company_scope ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
      USING (NOT (SELECT public.is_tally_bridge()) OR coo_bridge_fixture.company_allowed(company))
      WITH CHECK (NOT (SELECT public.is_tally_bridge()) OR coo_bridge_fixture.company_allowed(company))',t);
  END LOOP;
END $$;
