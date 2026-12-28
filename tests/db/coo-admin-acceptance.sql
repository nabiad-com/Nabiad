-- Real PostgreSQL execution against synthetic fixtures only. No real Auth/JWT.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() <> 'coo_admin_fixture' THEN RAISE EXCEPTION 'wrong fixture database'; END IF; END $$;

-- Test every callable admin RPC in every denied session scenario with role grants intact.
-- Anon: ACL; staff/boss/AAL1/missing/expired/mismatched/no-MFA/revoked: internal guard.
CREATE FUNCTION fixture.all_denied(label text) RETURNS void LANGUAGE plpgsql SET search_path='' AS $$
DECLARE stmt text; i int := 0;
BEGIN
 FOREACH stmt IN ARRAY ARRAY[
 'SELECT public.admin_create_user(''denied@example.test'',''Synthetic123!'',''Denied'',''staff'')',
 'SELECT public.admin_delete_user(''20000000-0000-4000-8000-000000000005'')',
 'SELECT public.admin_log_view_as(''20000000-0000-4000-8000-000000000003'',''view_as_start'')',
 'SELECT public.admin_login_status()',
 'SELECT public.admin_reset_login_verification(''20000000-0000-4000-8000-000000000003'',''email'')',
 'SELECT public.admin_revoke_sessions(''20000000-0000-4000-8000-000000000003'',NULL)',
 'SELECT public.admin_set_avatar(''20000000-0000-4000-8000-000000000003'',NULL)',
 'SELECT public.admin_set_email(''20000000-0000-4000-8000-000000000003'',''denied@example.test'')',
 'SELECT public.admin_set_password(''20000000-0000-4000-8000-000000000003'',''Synthetic123!'')',
 'SELECT public.admin_set_sales_groups(''20000000-0000-4000-8000-000000000003'',''Synthetic Co'',ARRAY[''Group A''])',
 'SELECT public.admin_view_as_scope(''20000000-0000-4000-8000-000000000003'')',
 'SELECT * FROM public.admin_user_security()',
 'SELECT * FROM public.admin_sessions(''20000000-0000-4000-8000-000000000003'')',
 'SELECT public.admin_reset_2fa(''20000000-0000-4000-8000-000000000003'')',
 'SELECT public.admin_set_module_access(''20000000-0000-4000-8000-000000000003'',''{}''::jsonb)',
 'SELECT public.admin_set_login_policy(true,true,true)'
 ] LOOP
 i := i+1; PERFORM fixture.denied(stmt,'42501',label||' RPC '||i);
 END LOOP;
END $$;
SET ROLE anon;
SELECT fixture.claim(NULL,NULL,NULL);
SELECT fixture.all_denied('anon');
RESET ROLE;
SET ROLE authenticated;
SELECT fixture.claim('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000004','aal2');
SELECT fixture.all_denied('staff');
SELECT fixture.ok((SELECT count(*) FROM public.profiles WHERE id='20000000-0000-4000-8000-000000000001')=1,'staff can see own profile');
WITH changed AS (UPDATE public.profiles SET role='admin' WHERE id='20000000-0000-4000-8000-000000000001' RETURNING id) SELECT fixture.ok((SELECT count(*) FROM changed)=0,'RLS denies staff self-promotion');
SELECT fixture.claim('20000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000006','aal2');
SELECT fixture.all_denied('boss');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002','aal1');
SELECT fixture.all_denied('admin AAL1');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002','aal2');
SELECT fixture.all_denied('AAL2 claim with AAL1 session');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001',NULL,'aal2');
SELECT fixture.all_denied('missing session');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000003','aal2');
SELECT fixture.all_denied('expired session');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000004','aal2');
SELECT fixture.all_denied('wrong owner session');
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000099','aal2');
SELECT fixture.all_denied('revoked session');
RESET ROLE;
DELETE FROM auth.mfa_factors WHERE user_id='20000000-0000-4000-8000-000000000004';
SET ROLE authenticated;
SELECT fixture.claim('20000000-0000-4000-8000-000000000004','30000000-0000-4000-8000-000000000005','aal2');
SELECT fixture.all_denied('admin without verified factor');
RESET ROLE;
INSERT INTO auth.mfa_factors(user_id,status) VALUES('20000000-0000-4000-8000-000000000004','verified');

-- Positive owner workflow, direct-write negative cases.
SET ROLE authenticated;
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','aal2');
SELECT fixture.denied('SELECT public.coo_admin_verified()','42501','helper ACL');
SELECT fixture.denied('UPDATE auth.users SET email=''illegal@example.test''','42501','direct Auth write');
SELECT fixture.denied('INSERT INTO public.audit_log(tbl) VALUES(''forged'')','42501','direct audit forgery');
SELECT fixture.denied('UPDATE public.audit_log SET action=''forged''','42501','direct audit modification');
SELECT fixture.denied('DELETE FROM public.audit_log','42501','direct audit deletion');
SELECT fixture.denied('INSERT INTO public.profiles(id) VALUES(gen_random_uuid())','42501','direct profile insert');
SELECT fixture.denied('DELETE FROM public.profiles WHERE id=''20000000-0000-4000-8000-000000000005''','42501','direct profile delete');
SELECT fixture.denied('UPDATE public.profiles SET active=true WHERE id=''10000000-0000-4000-8000-000000000002''','42501','historical profile reactivation');
SELECT fixture.denied('UPDATE public.profiles SET active=false WHERE id=''10000000-0000-4000-8000-000000000001''','42501','owner deactivation');
SELECT fixture.denied('UPDATE public.profiles SET role=''staff'' WHERE id=''10000000-0000-4000-8000-000000000001''','42501','owner demotion');
SELECT fixture.denied('UPDATE public.profiles SET email=''drift@example.test'' WHERE id=''20000000-0000-4000-8000-000000000001''','42501','profile email drift');
SELECT fixture.denied('UPDATE public.profiles SET module_access=''[]''::jsonb WHERE id=''20000000-0000-4000-8000-000000000001''','22023','direct invalid module config');
SELECT fixture.denied('INSERT INTO public.sales_group_access(user_id,company,grp) VALUES(''20000000-0000-4000-8000-000000000003'',''Synthetic Co'',''Forged'')','42501','direct sales access');
SELECT fixture.denied('SELECT public.admin_set_password(''10000000-0000-4000-8000-000000000001'',''Synthetic123!'')','42501','owner password protected');
SELECT fixture.denied('SELECT public.admin_delete_user(''10000000-0000-4000-8000-000000000002'')','42501','historical delete protected');
SELECT fixture.denied('SELECT public.admin_delete_user(''20000000-0000-4000-8000-000000000001'')','P0001','active delete blocked');
SELECT fixture.denied('SELECT public.admin_delete_user(''20000000-0000-4000-8000-000000000006'')','23503','referenced accounting user delete rolled back');
SELECT fixture.denied('SELECT public.admin_create_user(NULL,''Synthetic123!'',''Fixture'',''staff'')','P0001','null email');
SELECT fixture.denied('SELECT public.admin_create_user(''invalid'',''Synthetic123!'',''Fixture'',''staff'')','P0001','bad email');
SELECT fixture.denied('SELECT public.admin_create_user(''synthetic1@example.test'',''Synthetic123!'',''Fixture'',''staff'')','P0001','duplicate email');
SELECT fixture.denied('SELECT public.admin_create_user(''new@example.test'',''short'',''Fixture'',''staff'')','P0001','short password');
SELECT fixture.denied('SELECT public.admin_create_user(''new@example.test'',repeat(''x'',73),''Fixture'',''staff'')','P0001','bcrypt byte limit');
SELECT fixture.denied('SELECT public.admin_create_user(''new@example.test'',''Synthetic123!'',''Fixture'',NULL)','P0001','null role');
SELECT fixture.denied('SELECT public.admin_create_user(''new@example.test'',''Synthetic123!'',''Fixture'',''superuser'')','P0001','unknown role');
SELECT public.admin_create_user('new@example.test','Synthetic123!','Synthetic New','staff') AS created_uid \gset
SELECT fixture.ok((SELECT active AND role='staff' FROM public.profiles WHERE id=:'created_uid'::uuid),'new active staff profile');
SELECT fixture.ok((SELECT count(*) FROM public.admin_user_security() WHERE user_id::text LIKE '10000000-%' AND user_id<>'10000000-0000-4000-8000-000000000001')=0,'historical excluded from Admin security list');
SELECT fixture.ok((public.admin_login_status() IS NOT NULL),'login status');
SELECT fixture.ok((SELECT count(*) FROM public.admin_sessions('10000000-0000-4000-8000-000000000001'))=2,'session listing excludes expired');
SELECT fixture.ok((public.admin_view_as_scope('20000000-0000-4000-8000-000000000003')->>'scoped')='true','sales view scope');
SELECT fixture.ok((public.admin_view_as_scope('20000000-0000-4000-8000-000000000001')->>'scoped')='false','staff view scope');
SELECT fixture.denied('SELECT public.admin_view_as_scope(''20000000-0000-4000-8000-000000000004'')','42501','cannot preview admin');
SELECT public.admin_log_view_as('20000000-0000-4000-8000-000000000003','view_as_start');
SELECT public.admin_log_view_as('20000000-0000-4000-8000-000000000003','view_as_end');
SELECT fixture.ok(public.admin_set_sales_groups('20000000-0000-4000-8000-000000000003','Synthetic Co',ARRAY['Group A',' Group A ','Group B'])=2,'sales groups unique normalized');
SELECT public.admin_set_module_access('20000000-0000-4000-8000-000000000003','{"sales":true}'::jsonb);
SELECT fixture.ok((SELECT module_access FROM public.profiles WHERE id='20000000-0000-4000-8000-000000000003')='{"sales":true}'::jsonb,'module access changed');
SELECT fixture.denied('SELECT public.admin_set_login_policy(NULL,true,true)','22023','invalid login policy');
SELECT fixture.ok((public.admin_set_login_policy(true,true,true)->>'sales_2fa')='true','login policy changed');
SELECT public.admin_set_avatar('20000000-0000-4000-8000-000000000003','data:image/png;base64,AA==');
SELECT public.admin_set_avatar('20000000-0000-4000-8000-000000000003',NULL);
SELECT public.admin_set_email(:'created_uid'::uuid,'renamed@example.test');
SELECT public.admin_set_password(:'created_uid'::uuid,'Synthetic456!');
RESET ROLE;
SELECT fixture.ok((SELECT email='renamed@example.test' AND encrypted_password=extensions.crypt('Synthetic456!',encrypted_password) FROM auth.users WHERE id=:'created_uid'::uuid),'Auth email and bcrypt password persisted');
SELECT fixture.ok((SELECT identity_data->>'email'='renamed@example.test' FROM auth.identities WHERE user_id=:'created_uid'::uuid AND provider='email'),'Auth email identity updated');
SET ROLE authenticated;
SELECT fixture.ok(public.admin_revoke_sessions('20000000-0000-4000-8000-000000000001',NULL)=1,'revoke staff session');
SELECT fixture.ok(public.admin_reset_login_verification('20000000-0000-4000-8000-000000000003','email'),'reset sales verification');
UPDATE public.profiles SET active=false WHERE id=:'created_uid'::uuid;
SELECT public.admin_delete_user(:'created_uid'::uuid);
RESET ROLE;

-- Verify persisted Auth and audit state with fixture owner (never exposed to authenticated role).
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM auth.users WHERE id=:'created_uid'::uuid),'deleted Auth user');
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM auth.identities WHERE user_id=:'created_uid'::uuid),'deleted associated identity');
SELECT fixture.ok(EXISTS(SELECT 1 FROM public.fixture_accounting_ref WHERE id=1) AND EXISTS(SELECT 1 FROM auth.users WHERE id='20000000-0000-4000-8000-000000000006'),'accounting FK preserved blocked deletion');
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM auth.users WHERE email='denied@example.test'),'negative RPCs did not create users');
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM public.audit_log WHERE new::text LIKE '%Synthetic123!%' OR new::text LIKE '%Synthetic456!%'),'no plaintext passwords in audit');
SELECT fixture.ok(EXISTS(SELECT 1 FROM public.audit_log WHERE user_id='10000000-0000-4000-8000-000000000001' AND new->>'event'='password_reset'),'audit actor and event recorded');
SELECT fixture.ok((SELECT count(*) FROM public.profiles WHERE id::text LIKE '10000000-%' AND active=false)=7,'seven protected accounts retained');
SELECT fixture.ok((SELECT active AND role='admin' FROM public.profiles WHERE id='10000000-0000-4000-8000-000000000001'),'owner retained');
-- Direct signup is inactive staff, even if raw metadata claims admin.
SELECT fixture.claim(NULL,NULL,NULL);
INSERT INTO auth.users(id,email,raw_user_meta_data) VALUES('20000000-0000-4000-8000-000000000050','signup@example.test','{"role":"admin","name":"Synthetic"}');
SELECT fixture.ok((SELECT role='staff' AND NOT active FROM public.profiles WHERE id='20000000-0000-4000-8000-000000000050'),'signup fails closed');
-- Role change and 2FA reset revoke current sessions.
INSERT INTO auth.sessions(id,user_id,aal) VALUES('30000000-0000-4000-8000-000000000050','20000000-0000-4000-8000-000000000001','aal2');
SET ROLE authenticated;
SELECT fixture.claim('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','aal2');
UPDATE public.profiles SET role='boss' WHERE id='20000000-0000-4000-8000-000000000001';
RESET ROLE;
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM auth.sessions WHERE user_id='20000000-0000-4000-8000-000000000001'),'role change revokes session');
SET ROLE authenticated;
SELECT fixture.claim('20000000-0000-4000-8000-000000000004','30000000-0000-4000-8000-000000000005','aal2');
SELECT public.admin_reset_2fa('20000000-0000-4000-8000-000000000004');
RESET ROLE;
SELECT fixture.ok(NOT EXISTS(SELECT 1 FROM auth.mfa_factors WHERE user_id='20000000-0000-4000-8000-000000000004') AND NOT EXISTS(SELECT 1 FROM auth.sessions WHERE user_id='20000000-0000-4000-8000-000000000004'),'self MFA reset revokes current session');
SELECT fixture.claim(NULL,NULL,NULL);
SELECT 'COO_SYNTHETIC_PG_ACCEPTANCE_PASSED' AS outcome;
