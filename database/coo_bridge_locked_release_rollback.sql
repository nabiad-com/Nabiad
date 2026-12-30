-- Locked schema-only COO rollback, review candidate.
-- ONLY qllipgerovlypjokfvpx after verifying exact release and backup.
-- No data destruction: rollback refuses any registered bridge or new records.
-- Supports both completed migration pair and a partial first-only migration.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
LOCK TABLE public.tally_bridge_users IN ACCESS EXCLUSIVE MODE;
DO $$
DECLARE t text; n bigint; conf text;
BEGIN
 IF to_regnamespace('coo_bridge_private') IS NULL OR to_regprocedure('public.coo_bridge_request_guard()') IS NULL
 OR EXISTS(SELECT 1 FROM public.tally_bridge_users)
 THEN RAISE EXCEPTION 'Rollback refused: missing scoped release or registered bridge'; END IF;
 SELECT s INTO conf FROM pg_roles r CROSS JOIN LATERAL unnest(r.rolconfig) s
 WHERE r.rolname='authenticator' AND s LIKE 'pgrst.db_pre_request=%';
 IF conf IS DISTINCT FROM 'pgrst.db_pre_request=public.coo_bridge_request_guard'
 THEN RAISE EXCEPTION 'Rollback refused: unexpected request guard'; END IF;
 FOREACH t IN ARRAY ARRAY['public.coo_voucher_type_map','public.coo_backfill_receipts','public.coo_inventory_vouchers','public.coo_backfill_exceptions','coo_bridge_private.company_access','coo_bridge_private.backfill_operators'] LOOP
  IF to_regclass(t) IS NOT NULL THEN
   EXECUTE format('LOCK TABLE %I.%I IN ACCESS EXCLUSIVE MODE',split_part(t,'.',1),split_part(t,'.',2));
   EXECUTE format('SELECT count(*) FROM %I.%I',split_part(t,'.',1),split_part(t,'.',2)) INTO n;
   IF n<>0 THEN RAISE EXCEPTION 'Rollback refused: release contains records'; END IF;
  END IF;
 END LOOP;
END $$;
ALTER ROLE authenticator SET pgrst.db_pre_request='public.api_request_guard';
DROP TRIGGER IF EXISTS coo_backfill_identity_guard ON public.tally_vouchers;
DROP POLICY IF EXISTS coo_backfill_no_direct_insert ON public.tally_vouchers;
DROP POLICY IF EXISTS coo_backfill_no_direct_update ON public.tally_vouchers;
DROP POLICY IF EXISTS coo_backfill_no_direct_delete ON public.tally_vouchers;
DROP POLICY coo_bridge_company_scope ON public.tally_ledgers;
DROP POLICY coo_bridge_company_scope ON public.tally_vouchers;
DROP POLICY coo_bridge_company_scope ON public.tally_sync_runs;
DROP POLICY coo_bridge_company_scope ON public.tally_groups;
DROP POLICY coo_bridge_company_scope ON public.tally_stock;
DROP FUNCTION IF EXISTS public.coo_backfill_apply(text,jsonb);
DROP FUNCTION IF EXISTS public.coo_backfill_approve_type(text,text,text);
DROP FUNCTION IF EXISTS public.coo_backfill_ack_exception(bigint,text);
DROP FUNCTION public.coo_bridge_request_guard();
DROP FUNCTION IF EXISTS coo_bridge_private.apply_backfill(text,jsonb);
DROP FUNCTION IF EXISTS coo_bridge_private.approve_type(text,text,text);
DROP FUNCTION IF EXISTS coo_bridge_private.ack_exception(bigint,text);
DROP FUNCTION IF EXISTS coo_bridge_private.protect_backfill_identity();
DROP TABLE IF EXISTS public.coo_inventory_vouchers;
DROP TABLE IF EXISTS public.coo_backfill_receipts;
DROP TABLE IF EXISTS public.coo_backfill_exceptions;
DROP TABLE IF EXISTS public.coo_voucher_type_map;
DROP INDEX IF EXISTS public.coo_backfill_canonical_voucher_identity;
DROP FUNCTION IF EXISTS coo_bridge_private.backfill_operator();
DROP FUNCTION IF EXISTS coo_bridge_private.backfill_admin();
DROP FUNCTION IF EXISTS coo_bridge_private.builtin_kind(text);
DROP TABLE IF EXISTS coo_bridge_private.backfill_operators;
DROP FUNCTION coo_bridge_private.company_allowed(text);
DROP TABLE coo_bridge_private.company_access;
-- RESTRICT by default; unexpected objects stop the whole transaction.
DROP SCHEMA coo_bridge_private;
-- Exact function and ACL observed in the pre-release COO production catalog.
CREATE OR REPLACE FUNCTION public.is_tally_bridge()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ select exists (select 1 from public.tally_bridge_users where user_id = auth.uid()) $function$;
REVOKE ALL ON FUNCTION public.is_tally_bridge() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.is_tally_bridge() TO authenticated;
COMMIT;
NOTIFY pgrst,'reload schema';
NOTIFY pgrst,'reload config';
