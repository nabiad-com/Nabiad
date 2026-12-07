-- COO only. Restores legacy RPC compatibility, with verified-admin MFA and historical UID protection. No user operations invoked by this migration.
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE email='coo@nabiad.com' AND role='admin' AND active) THEN RAISE EXCEPTION 'Wrong COO target'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.admin_create_user(p_email text, p_password text, p_name text, p_role text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'auth'
AS $function$
declare uid uuid := gen_random_uuid(); em text := lower(trim(p_email)); nm text := nullif(trim(coalesce(p_name,'')), '');
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF;
  if em is null or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
  if length(coalesce(p_password,'')) < 10 or octet_length(p_password) > 72 then raise exception 'weak_password'; end if;
  if p_role is null or p_role not in ('admin','staff','boss','sales') then raise exception 'bad_role'; end if;
  if exists (select 1 from auth.users where lower(email) = em) then raise exception 'email_exists'; end if;
  insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,email_change_token_new,email_change)
  values ('00000000-0000-0000-0000-000000000000',uid,'authenticated','authenticated',em,crypt(p_password,gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,jsonb_build_object('name',coalesce(nm,split_part(em,'@',1))),now(),now(),'','','','');
  insert into auth.identities(id,user_id,provider_id,provider,identity_data,last_sign_in_at,created_at,updated_at)
  values (gen_random_uuid(),uid,uid::text,'email',jsonb_build_object('sub',uid::text,'email',em,'email_verified',true,'phone_verified',false),now(),now(),now());
  update public.profiles set name = coalesce(nm,name), role = p_role, active = true where id = uid;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','insert',em,jsonb_build_object('role',p_role,'event','user_created'));
  return uid;
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_create_user(text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_user(text,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_user(p_user uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare em text; act boolean; r text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if p_user = auth.uid() then raise exception 'cannot_delete_self'; end if;
  select email, active, role into em, act, r from public.profiles where id = p_user; if em is null then raise exception 'no_user'; end if;
  if act then raise exception 'deactivate_first'; end if;
  insert into public.audit_log(user_name,tbl,action,row_key,old) values ((select name from public.profiles where id = auth.uid()),'users','delete',em,jsonb_build_object('role',r,'event','user_deleted'));
  delete from auth.users where id = p_user;
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_delete_user(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_user(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_email(p_user uuid, p_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare em text := lower(btrim(p_email)); old text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if em is null or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
  select email into old from public.profiles where id = p_user; if old is null then raise exception 'no_user'; end if;
  if exists (select 1 from auth.users where lower(email) = em and id <> p_user) then raise exception 'email_exists'; end if;
  update auth.users set email = em, updated_at = now() where id = p_user;
  update auth.identities set identity_data = identity_data || jsonb_build_object('email', em), updated_at = now() where user_id = p_user and provider = 'email';
  update public.profiles set email = em where id = p_user;
  delete from auth.sessions where user_id = p_user and p_user <> auth.uid();
  insert into public.audit_log(user_name,tbl,action,row_key,old,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('email',old),jsonb_build_object('email',em,'event','email_changed'));
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_email(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_email(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_password(p_user uuid, p_password text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'auth'
AS $function$
declare em text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if length(coalesce(p_password,'')) < 10 or octet_length(p_password) > 72 then raise exception 'weak_password'; end if;
  update auth.users set encrypted_password = crypt(p_password,gen_salt('bf')), updated_at = now() where id = p_user returning email into em;
  if em is null then raise exception 'no_user'; end if;
  if p_user is distinct from auth.uid() then delete from auth.sessions where user_id = p_user; end if;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','password_reset'));
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_password(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_password(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_revoke_sessions(p_user uuid, p_session uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare n int; em text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  select email into em from public.profiles where id = p_user; if em is null then raise exception 'no_user'; end if;
  delete from auth.sessions where user_id = p_user and (p_session is null or id = p_session); get diagnostics n = row_count;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','force_logout','sessions',n));
  return n;
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_revoke_sessions(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_revoke_sessions(uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_reset_login_verification(p_user uuid, p_what text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if p_what = 'email' then delete from public.login_verifications where user_id = p_user;
  elsif p_what = 'phone' then update auth.users set phone = null, phone_confirmed_at = null, phone_change = '', phone_change_token = '' where id = p_user;
  else raise exception 'bad_kind'; end if;
  insert into public.audit_log(user_name, tbl, action, row_key, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', p_user::text, jsonb_build_object('event', 'login_verification_reset', 'what', p_what));
  return true;
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_reset_login_verification(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_login_verification(uuid,text) TO authenticated;
NOTIFY pgrst, 'reload schema';