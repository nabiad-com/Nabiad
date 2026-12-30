-- COO BRIDGE SECURITY CANDIDATE. Review only; NEVER apply to Original NABIAD.
-- External project identity check required: qllipgerovlypjokfvpx.
-- Owner approval, independent backup, current schema/catalog check and rollback
-- acceptance required before production application. Does not provision weights,
-- users, data, posting or sync. Tested against disposable reconstructed schema.
BEGIN;
DO $$
DECLARE t text; config text;
BEGIN
 IF to_regclass('public.tally_bridge_users') IS NULL OR EXISTS(SELECT 1 FROM public.tally_bridge_users)
 THEN RAISE EXCEPTION 'COO bridge security requires zero registered bridges before migration'; END IF;
 SELECT s INTO config FROM pg_roles r, unnest(r.rolconfig) s
 WHERE r.rolname='authenticator' AND s LIKE 'pgrst.db_pre_request=%';
 IF config IS DISTINCT FROM 'pgrst.db_pre_request=public.api_request_guard'
 OR to_regprocedure('public.api_request_guard()') IS NULL
 OR to_regprocedure('public.is_tally_bridge()') IS NULL
 THEN RAISE EXCEPTION 'Existing pre-request/bridge schema mismatch; stop'; END IF;
 FOREACH t IN ARRAY ARRAY['tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
                WHERE n.nspname='public' AND c.relname=t AND c.relrowsecurity)
  THEN RAISE EXCEPTION 'Missing protected mirror table: %',t; END IF;
 END LOOP;
END $$;

-- No grants let clients change scope or enumerate another identity's mapping.
CREATE SCHEMA coo_bridge_private;
REVOKE ALL ON SCHEMA coo_bridge_private FROM PUBLIC,anon,authenticated;
CREATE TABLE coo_bridge_private.company_access (
 user_id uuid NOT NULL REFERENCES public.tally_bridge_users(user_id) ON DELETE CASCADE,
 company text NOT NULL CHECK (length(btrim(company)) BETWEEN 1 AND 300 AND company=btrim(company)),
 PRIMARY KEY(user_id,company)
);
ALTER TABLE coo_bridge_private.company_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE coo_bridge_private.company_access FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA coo_bridge_private TO authenticated;

-- Owner-held live session, non-banned non-anonymous identity and role separation.
CREATE OR REPLACE FUNCTION public.is_tally_bridge() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS (
  SELECT 1 FROM public.tally_bridge_users b
  JOIN auth.users u ON u.id=b.user_id
  JOIN auth.sessions s ON s.user_id=b.user_id
  WHERE b.user_id=(SELECT auth.uid())
    AND s.id::text=(SELECT auth.jwt()->>'session_id')
    AND (s.not_after IS NULL OR s.not_after>now())
    AND (u.banned_until IS NULL OR u.banned_until<=now())
    AND coalesce((SELECT auth.jwt()->>'is_anonymous'),'false') <> 'true'
    AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=b.user_id)
 )
$$;
REVOKE ALL ON FUNCTION public.is_tally_bridge() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_tally_bridge() TO authenticated;

CREATE FUNCTION coo_bridge_private.company_allowed(p_company text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS (SELECT 1 FROM coo_bridge_private.company_access a
 WHERE a.user_id=(SELECT auth.uid()) AND a.company=p_company)
$$;
REVOKE ALL ON FUNCTION coo_bridge_private.company_allowed(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION coo_bridge_private.company_allowed(text) TO authenticated;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock'] LOOP
  EXECUTE format('CREATE POLICY coo_bridge_company_scope ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
    USING (NOT (SELECT public.is_tally_bridge()) OR coo_bridge_private.company_allowed(company))
    WITH CHECK (NOT (SELECT public.is_tally_bridge()) OR coo_bridge_private.company_allowed(company))',t);
 END LOOP;
END $$;
-- Preserve the existing application/Sales gate for non-bridge users. Registered
-- bridge identities can only access mirror tables; no posting/RPC or DELETE.
CREATE FUNCTION public.coo_bridge_request_guard() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p text := btrim(coalesce(current_setting('request.path',true),''),'/');
        m text := coalesce(current_setting('request.method',true),'');
BEGIN
 IF EXISTS(SELECT 1 FROM public.tally_bridge_users b WHERE b.user_id=(SELECT auth.uid())) THEN
   IF NOT public.is_tally_bridge()
      OR p NOT IN ('tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock')
      OR m NOT IN ('GET','HEAD','POST','PATCH')
   THEN RAISE EXCEPTION 'COO bridge request denied' USING ERRCODE='42501'; END IF;
 ELSE
   PERFORM public.api_request_guard();
 END IF;
END $$;
REVOKE ALL ON FUNCTION public.coo_bridge_request_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.coo_bridge_request_guard() TO anon,authenticated;
ALTER ROLE authenticator SET pgrst.db_pre_request='public.coo_bridge_request_guard';
COMMIT;
NOTIFY pgrst,'reload schema';
NOTIFY pgrst,'reload config';
