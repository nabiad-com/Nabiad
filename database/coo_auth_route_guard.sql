-- COO-AUTH-02, proposed, NOT applied. Requires separately approved PR #9 SQL first.
-- Confirm COO project ref qllipgerovlypjokfvpx outside SQL. Never run on Original NABIAD.
-- Protect the existing application RLS/role gates; do not replace Supabase Auth or alter data.
BEGIN;
DO $preflight$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM public.profiles p JOIN auth.users u ON u.id=p.id
   WHERE p.id='a5109221-2117-44ef-be69-2b4e685b14e3'::uuid AND p.email='coo@nabiad.com'
     AND lower(u.email)=lower(p.email) AND p.active AND p.role='admin'
     AND (u.banned_until IS NULL OR u.banned_until<=now()))
 OR (SELECT count(*) FROM public.profiles WHERE id IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) AND NOT active) <> 7
 OR to_regprocedure('public.coo_admin_verified()') IS NULL
 OR to_regprocedure('public.my_role()') IS NULL
 OR md5(pg_get_functiondef(to_regprocedure('public.my_role()'))) <> '34155070051431657a8a1e4116613a0b'
 THEN RAISE EXCEPTION 'COO compatibility or identity mismatch; stop'; END IF;
 IF EXISTS (SELECT 1 FROM public.profiles p WHERE p.active AND p.role IN ('admin','boss')
   AND NOT EXISTS(SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p.id AND f.status='verified'))
 THEN RAISE EXCEPTION 'Verified MFA required for each active Admin/Boss before migration'; END IF;
END;
$preflight$;

-- Existing RLS and RPCs use my_role(). Use role from live profiles (not user_metadata),
-- require an owned, non-expired GoTrue session, enforce account ban/deactivation,
-- and require both a verified factor and matching JWT/database AAL2 for Admin/Boss.
-- Staff/Sales without a verified factor retain password access under existing rules.
-- Sales login policy remains in api_request_guard; no Tally/Bridge functions are modified.
CREATE OR REPLACE FUNCTION public.my_role()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $role$
 SELECT p.role
 FROM public.profiles p
 JOIN auth.users u ON u.id=p.id
 WHERE p.id=(SELECT auth.uid()) AND p.active IS TRUE
   AND p.role IN ('admin','boss','staff','sales')
   AND coalesce((SELECT auth.jwt()->>'is_anonymous'),'false') <> 'true'
   AND (u.banned_until IS NULL OR u.banned_until<=now())
   AND EXISTS (
     SELECT 1 FROM auth.sessions s
     WHERE s.user_id=p.id AND s.id::text=(SELECT auth.jwt()->>'session_id')
       AND (s.not_after IS NULL OR s.not_after>now())
       AND ((SELECT auth.jwt()->>'aal') IS DISTINCT FROM 'aal2' OR s.aal::text='aal2')
   )
   AND (
     (p.role NOT IN ('admin','boss') AND NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p.id AND f.status='verified'))
     OR ((SELECT auth.jwt()->>'aal')='aal2'
         AND EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p.id AND f.status='verified'))
   );
$role$;
REVOKE EXECUTE ON FUNCTION public.my_role() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_role() TO authenticated;

-- PR #4's sixteen guarded Admin RPCs inherit the same additional ban,
-- anonymous-session and live-role checks. No blanket privilege grants.
CREATE OR REPLACE FUNCTION public.coo_admin_verified()
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $admin$
BEGIN
 IF public.my_role() IS DISTINCT FROM 'admin' THEN
  RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501';
 END IF;
END;
$admin$;
REVOKE ALL ON FUNCTION public.coo_admin_verified() FROM PUBLIC, anon, authenticated;
COMMIT;
NOTIFY pgrst,'reload schema';
