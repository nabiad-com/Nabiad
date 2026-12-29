-- COO-REL-01 read-only catalog preflight; do NOT run against Original NABIAD.
-- Confirm the dashboard project URL explicitly identifies qllipgerovlypjokfvpx.
-- Do not paste a database password, JWT, real data or API key into a report.
-- No auth rows, email addresses, IDs, function bodies, credentials or configuration values returned.
BEGIN TRANSACTION READ ONLY;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '3s';
WITH expected(schema_name,table_name,columns_needed) AS (
 VALUES
 ('auth','users','id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,email_change_token_new,email_change,email_change_token_current,reauthentication_token,phone_change,phone_change_token,phone,phone_confirmed_at,last_sign_in_at,banned_until'),
 ('auth','identities','id,user_id,provider_id,provider,identity_data,last_sign_in_at,created_at,updated_at'),
 ('auth','sessions','id,user_id,aal,not_after,refreshed_at,updated_at,created_at,user_agent,ip'),
 ('auth','mfa_factors','id,user_id,status'),
 ('public','profiles','id,email,name,role,active,module_access,sales_person_id'),
 ('public','audit_log','user_name,tbl,action,row_key,old,new'),
 ('public','user_avatars','user_id,img,updated_at'),
 ('public','app_login_policy','id,sales_email,sales_phone,sales_2fa,updated_by,updated_at'),
 ('public','login_verifications','user_id,email,email_verified_at'),
 ('public','sales_group_access','user_id,company,grp,created_by'),
 ('public','dist_asms','id,name,level')
), missing AS (
 SELECT schema_name,table_name,col
 FROM expected CROSS JOIN LATERAL unnest(string_to_array(columns_needed,',')) AS col
 WHERE NOT EXISTS (
  SELECT 1 FROM information_schema.columns c
  WHERE c.table_schema=schema_name AND c.table_name=expected.table_name AND c.column_name=col)
)
SELECT 'required_columns_missing' AS check_name, coalesce(jsonb_agg(schema_name||'.'||table_name||'.'||col),'[]'::jsonb) AS result FROM missing;
SELECT 'auth_identity_column_types' AS check_name,
 jsonb_object_agg(table_name||'.'||column_name,udt_name) AS result
FROM information_schema.columns WHERE table_schema='auth' AND
((table_name='users' AND column_name IN ('id','encrypted_password','banned_until'))
 OR (table_name='identities' AND column_name IN ('id','user_id','provider_id','identity_data'))
 OR (table_name='sessions' AND column_name IN ('id','user_id','aal','not_after','ip'))
 OR (table_name='mfa_factors' AND column_name IN ('id','user_id','status')));
SELECT 'required_dependencies' AS check_name,jsonb_build_object(
 'pgcrypto_crypt',to_regprocedure('extensions.crypt(text,text)') IS NOT NULL,
 'pgcrypto_gen_salt',to_regprocedure('extensions.gen_salt(text)') IS NOT NULL,
 'sales_party_ids_of',to_regprocedure('public.sales_party_ids_of(uuid)') IS NOT NULL,
 'sales_party_ids',to_regprocedure('public.sales_party_ids(uuid)') IS NOT NULL,
 'sales_team_ids',to_regprocedure('public.sales_team_ids(uuid)') IS NOT NULL,
 'profile_provision_function',to_regprocedure('public.handle_new_user()') IS NOT NULL,
 'my_role_function',to_regprocedure('public.my_role()') IS NOT NULL,
 'profile_provision_enabled',EXISTS(SELECT 1 FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid JOIN pg_namespace n ON n.oid=p.pronamespace WHERE t.tgrelid=to_regclass('auth.users') AND n.nspname='public' AND p.proname='handle_new_user' AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')),
 'manufacturing_schema_already_exists',to_regnamespace('coo_mfg') IS NOT NULL,
 'admin_guard_already_exists',to_regprocedure('public.coo_admin_verified()') IS NOT NULL
) AS result;
-- Identity counts only. No identifying information returned.
SELECT 'identity_markers' AS check_name,jsonb_build_object(
 'owner_active_admin',EXISTS (SELECT 1 FROM public.profiles p JOIN auth.users u ON p.id=u.id WHERE p.id='a5109221-2117-44ef-be69-2b4e685b14e3'::uuid AND p.email='coo@nabiad.com' AND p.role='admin' AND p.active AND lower(p.email)=lower(u.email)),
 'locked_historical_count',(SELECT count(*) FROM public.profiles WHERE id IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) AND active IS FALSE),
 'active_admin_count',(SELECT count(*) FROM public.profiles WHERE role='admin' AND active)
) AS result;
SELECT 'public_table_rls' AS check_name,jsonb_object_agg(c.relname,c.relrowsecurity) AS result
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relkind IN ('r','p');
SELECT 'rpc_catalog' AS check_name,jsonb_agg(jsonb_build_object(
 'signature',p.oid::regprocedure::text,'owner',pg_get_userbyid(p.proowner),
 'security_definer',p.prosecdef,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
 'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),
 'definition_fingerprint',md5(pg_get_functiondef(p.oid)))) AS result
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND (p.proname LIKE 'admin_%' OR p.proname IN ('my_role','handle_new_user','api_request_guard','sales_party_ids_of','sales_party_ids','sales_team_ids','audit_trg'));
SELECT 'auth_profile_fk_catalog' AS check_name,jsonb_agg(jsonb_build_object(
 'table',conrelid::regclass::text,'constraint',conname,'references',confrelid::regclass::text,'delete_action',confdeltype)) AS result
FROM pg_constraint WHERE contype='f' AND confrelid IN (to_regclass('auth.users'),to_regclass('public.profiles'));
ROLLBACK;
