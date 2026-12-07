BEGIN;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id='a5109221-2117-44ef-be69-2b4e685b14e3' AND email='coo@nabiad.com' AND role='admin' AND active) THEN RAISE EXCEPTION 'Wrong COO target'; END IF; END $$;
CREATE OR REPLACE FUNCTION public.admin_create_user(p_email text, p_password text, p_name text, p_role text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'auth'
AS $function$
declare uid uuid := gen_random_uuid(); em text := lower(trim(p_email)); nm text := nullif(trim(coalesce(p_name,'')), '');
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
  if length(coalesce(p_password,'')) < 10 then raise exception 'weak_password'; end if;
  if p_role not in ('admin','staff','boss','sales') then raise exception 'bad_role'; end if;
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

CREATE OR REPLACE FUNCTION public.admin_log_view_as(p_target uuid, p_event text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target_email text; target_role text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_target IS NULL OR p_target IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if p_event is null or p_event not in ('view_as_start', 'view_as_end') then raise exception 'bad_event' using errcode = '22023'; end if;
  select p.email, p.role into target_email, target_role from public.profiles p where p.id = p_target;
  if not found then raise exception 'user_not_found' using errcode = 'P0002'; end if;
  if target_role = 'admin' or p_target = auth.uid() then raise exception 'user_not_previewable' using errcode = '42501'; end if;
  insert into public.audit_log(user_name, tbl, action, row_key, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', target_email,
      jsonb_build_object('event', p_event, 'role', target_role, 'target_id', p_target));
end
$function$;
REVOKE EXECUTE ON FUNCTION public.admin_log_view_as(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_log_view_as(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_login_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', p.id,
      'email_verified', v.email_verified_at is not null and lower(v.email) = lower(u.email), 'email_verified_at', v.email_verified_at,
      'phone', u.phone, 'phone_verified', u.phone_confirmed_at is not null,
      'has_2fa', exists (select 1 from auth.mfa_factors f where f.user_id = p.id and f.status = 'verified')))
    from public.profiles p join auth.users u on u.id = p.id left join public.login_verifications v on v.user_id = p.id
    where p.role = 'sales' and p.id not in ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid)), '[]'::jsonb);
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_login_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_login_status() TO authenticated;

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

CREATE OR REPLACE FUNCTION public.admin_set_avatar(p_user uuid, a text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare em text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  select email into em from public.profiles where id = p_user;
  if em is null then raise exception 'no_user'; end if;
  if a is null or a = '' then
    delete from public.user_avatars where user_id = p_user;
  else
    if length(a) > 150000 or a !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then
      raise exception 'bad_image';
    end if;
    insert into public.user_avatars(user_id, img, updated_at) values (p_user, a, now())
      on conflict (user_id) do update set img = excluded.img, updated_at = now();
  end if;
  insert into public.audit_log(user_name, tbl, action, row_key, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', em, jsonb_build_object('event', 'photo_changed'));
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_avatar(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_avatar(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_email(p_user uuid, p_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare em text := lower(btrim(p_email)); old text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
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
  if length(coalesce(p_password,'')) < 10 then raise exception 'weak_password'; end if;
  update auth.users set encrypted_password = crypt(p_password,gen_salt('bf')), updated_at = now() where id = p_user returning email into em;
  if em is null then raise exception 'no_user'; end if;
  if p_user is distinct from auth.uid() then delete from auth.sessions where user_id = p_user; end if;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','password_reset'));
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_password(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_password(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_sales_groups(p_user uuid, p_company text, p_groups text[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare before jsonb; n int;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_user IS NULL OR p_user IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  if not exists (select 1 from public.profiles where id = p_user and role = 'sales') then raise exception 'not_sales_user'; end if;
  if coalesce(btrim(p_company), '') = '' then raise exception 'bad_company'; end if;
  select coalesce(jsonb_agg(grp order by grp), '[]'::jsonb) into before from public.sales_group_access where user_id = p_user and company = p_company;
  delete from public.sales_group_access where user_id = p_user and company = p_company;
  insert into public.sales_group_access(user_id, company, grp, created_by)
    select p_user, p_company, g, (select name from public.profiles where id = auth.uid())
    from (select distinct btrim(x) g from unnest(coalesce(p_groups, '{}')) x where btrim(x) <> '') q;
  get diagnostics n = row_count;
  insert into public.audit_log(user_name, tbl, action, row_key, old, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', p_user::text,
      jsonb_build_object('sales_groups', before, 'company', p_company),
      jsonb_build_object('sales_groups', to_jsonb(coalesce(p_groups, '{}')), 'company', p_company, 'event', 'sales_groups_changed'));
  return n;
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_sales_groups(uuid,text,text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_sales_groups(uuid,text,text[]) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_view_as_scope(p_target uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare person uuid; trole text;
begin
  IF auth.uid() IS NULL OR public.my_role() IS DISTINCT FROM 'admin' OR coalesce(auth.jwt()->>'aal','') <> 'aal2' OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id=auth.uid() AND s.id::text=auth.jwt()->>'session_id' AND (s.not_after IS NULL OR s.not_after>now())) OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=auth.uid() AND f.status='verified') THEN RAISE EXCEPTION 'Verified admin session required' USING ERRCODE='42501'; END IF; IF p_target IS NULL OR p_target IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN RAISE EXCEPTION 'Historical account locked' USING ERRCODE='42501'; END IF;
  select pr.sales_person_id, pr.role into person, trole from public.profiles pr where pr.id = p_target;
  if trole = 'sales' then
    return jsonb_build_object('scoped', true, 'groups', true,
      'person', (select jsonb_build_object('id', a.id, 'name', a.name, 'level', a.level) from public.dist_asms a where a.id = person),
      'team', coalesce((select jsonb_agg(a.name) from public.dist_asms a where a.id = person), '[]'::jsonb),
      'party_ids', coalesce((select jsonb_agg(x) from public.sales_party_ids_of(p_target) x), '[]'::jsonb));
  end if;
  if person is null then return jsonb_build_object('scoped', false); end if;
  return jsonb_build_object(
    'scoped', true,
    'person', (select jsonb_build_object('id', a.id, 'name', a.name, 'level', a.level) from public.dist_asms a where a.id = person),
    'team', coalesce((select jsonb_agg(a.name order by a.name) from public.dist_asms a where a.id in (select public.sales_team_ids(person))), '[]'::jsonb),
    'party_ids', coalesce((select jsonb_agg(x) from public.sales_party_ids(p_target) x), '[]'::jsonb));
end $function$;
REVOKE EXECUTE ON FUNCTION public.admin_view_as_scope(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_view_as_scope(uuid) TO authenticated;

-- Transactional acceptance: no test account or test audit entries persist.
SAVEPOINT coo_rpc_acceptance;
DO $
DECLARE sid uuid;
BEGIN
 SELECT s.id INTO sid FROM auth.sessions s
 JOIN public.profiles p ON p.id=s.user_id
 WHERE p.id='a5109221-2117-44ef-be69-2b4e685b14e3' AND p.active AND p.role='admin'
 AND (s.not_after IS NULL OR s.not_after>now())
 ORDER BY s.created_at DESC LIMIT 1;
 IF sid IS NULL THEN RAISE EXCEPTION 'No active COO admin session for acceptance'; END IF;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','a5109221-2117-44ef-be69-2b4e685b14e3','role','authenticated','aal','aal2','session_id',sid)::text,true);
END $;
SET LOCAL ROLE authenticated;
DO $
DECLARE uid uuid; em text := 'coo-qa-'||gen_random_uuid()::text||'@example.invalid';
BEGIN
 IF public.my_role() IS DISTINCT FROM 'admin' THEN RAISE EXCEPTION 'Admin role test failed'; END IF;
 PERFORM public.admin_login_status();
 BEGIN
  PERFORM public.admin_set_password('1409e217-2b38-415e-a9e9-92d750f0687a','not-a-real-password');
  RAISE EXCEPTION 'Historical protection failed';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 uid := public.admin_create_user(em,gen_random_uuid()::text,'COO QA rollback','staff');
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=uid AND role='staff' AND active) THEN RAISE EXCEPTION 'Create profile test failed'; END IF;
 PERFORM public.admin_set_password(uid,gen_random_uuid()::text);
 PERFORM public.admin_set_email(uid,'changed-'||em);
 PERFORM public.admin_set_avatar(uid,NULL);
 PERFORM public.admin_view_as_scope(uid);
 PERFORM public.admin_log_view_as(uid,'view_as_start');
 PERFORM public.admin_log_view_as(uid,'view_as_end');
 PERFORM public.admin_revoke_sessions(uid,NULL);
 PERFORM public.admin_reset_login_verification(uid,'email');
 UPDATE public.profiles SET active=false WHERE id=uid;
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=uid AND NOT active) THEN RAISE EXCEPTION 'Deactivate test failed'; END IF;
 PERFORM public.admin_delete_user(uid);
 IF EXISTS(SELECT 1 FROM public.profiles WHERE id=uid) THEN RAISE EXCEPTION 'Delete test failed'; END IF;
END $;
RESET ROLE;
ROLLBACK TO SAVEPOINT coo_rpc_acceptance;
-- No-session caller must be rejected even with forged role/aal claims.
SAVEPOINT coo_rpc_negative;
SET LOCAL request.jwt.claims='{"sub":"a5109221-2117-44ef-be69-2b4e685b14e3","role":"authenticated","aal":"aal2"}';
SET LOCAL ROLE authenticated;
DO $
BEGIN
 BEGIN
  PERFORM public.admin_login_status();
  RAISE EXCEPTION 'No-session denial test failed';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $;
RESET ROLE;
ROLLBACK TO SAVEPOINT coo_rpc_negative;

NOTIFY pgrst, 'reload schema';
COMMIT;