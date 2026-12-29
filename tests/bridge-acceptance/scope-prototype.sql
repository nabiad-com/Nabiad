-- DISPOSABLE TEST ONLY. Never deploy or apply to a managed project.
-- Test whether restrictive company policies preserve mirror writes while denying
-- cross-company writes. Does not authorize posting RPCs or change production.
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
