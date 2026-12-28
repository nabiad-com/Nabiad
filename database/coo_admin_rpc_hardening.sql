-- COO Admin hardening; proposed migration, NOT applied. Review Auth schema compatibility first.
-- Requires separately approved isolated validation and production migration.
BEGIN;
-- Existing COO owner and seven locked historical accounts: fail closed on mismatch.
DO $coo_preflight$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = 'a5109221-2117-44ef-be69-2b4e685b14e3'::uuid AND email = 'coo@nabiad.com' AND role = 'admin' AND active)
     OR NOT EXISTS (SELECT 1 FROM auth.users u JOIN public.profiles p ON p.id = u.id WHERE p.id = 'a5109221-2117-44ef-be69-2b4e685b14e3'::uuid AND lower(u.email) = lower(p.email))
     OR (SELECT count(*) FROM public.profiles WHERE id IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid, '315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid, '3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid, '62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid, '84cab924-47d9-4030-874b-d08b091ed48c'::uuid, 'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid, 'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) AND active IS FALSE) <> 7
     OR to_regprocedure('extensions.crypt(text,text)') IS NULL
     OR to_regprocedure('extensions.gen_salt(text)') IS NULL THEN
    RAISE EXCEPTION 'COO identity or dependency mismatch';
  END IF;
END;
$coo_preflight$;

CREATE OR REPLACE FUNCTION public.coo_admin_verified()
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $guard$
BEGIN
  IF auth.uid() IS NULL OR coalesce(auth.jwt()->>'aal', '') <> 'aal2'
     OR NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.active IS TRUE AND p.role = 'admin')
     OR NOT EXISTS (SELECT 1 FROM auth.sessions s WHERE s.user_id = auth.uid()
       AND s.id::text = auth.jwt()->>'session_id' AND s.aal::text = 'aal2'
       AND (s.not_after IS NULL OR s.not_after > now()))
     OR NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = auth.uid() AND f.status = 'verified') THEN
    RAISE EXCEPTION 'Verified admin session required' USING ERRCODE = '42501';
  END IF;
END;
$guard$;
REVOKE ALL ON FUNCTION public.coo_admin_verified() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.coo_admin_target(p_target uuid, p_protect_owner boolean DEFAULT true)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $guard$
BEGIN
  IF p_target IS NULL OR p_target IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid, '315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid, '3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid, '62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid, '84cab924-47d9-4030-874b-d08b091ed48c'::uuid, 'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid, 'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid)
     OR (p_protect_owner AND p_target = 'a5109221-2117-44ef-be69-2b4e685b14e3'::uuid) THEN
    RAISE EXCEPTION 'Protected COO account' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_target) THEN
    RAISE EXCEPTION 'no_user' USING ERRCODE = 'P0002';
  END IF;
END;
$guard$;
REVOKE ALL ON FUNCTION public.coo_admin_target(uuid,boolean) FROM PUBLIC, anon, authenticated;

-- Protect direct profile changes (including PostgREST updates). Nested SECURITY
-- DEFINER calls can update profiles but still run this trigger. Migrations/system
-- maintenance without an Auth identity are not granted any new table privileges.
CREATE OR REPLACE FUNCTION public.coo_profile_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $guard$
BEGIN
  IF OLD.id IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid, '315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid, '3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid, '62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid, '84cab924-47d9-4030-874b-d08b091ed48c'::uuid, 'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid, 'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid) THEN
    RAISE EXCEPTION 'Protected COO account' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'DELETE' THEN
    IF OLD.id = 'a5109221-2117-44ef-be69-2b4e685b14e3'::uuid THEN RAISE EXCEPTION 'Protected COO owner' USING ERRCODE = '42501'; END IF;
    IF auth.uid() IS NOT NULL THEN PERFORM public.coo_admin_verified(); END IF;
    RETURN OLD;
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id THEN RAISE EXCEPTION 'Immutable profile ID' USING ERRCODE = '42501'; END IF;
  IF OLD.id = 'a5109221-2117-44ef-be69-2b4e685b14e3'::uuid AND (NEW.role IS DISTINCT FROM OLD.role OR NEW.active IS DISTINCT FROM OLD.active OR NEW.email IS DISTINCT FROM OLD.email) THEN
    RAISE EXCEPTION 'Protected COO owner' USING ERRCODE = '42501';
  END IF;
  IF auth.uid() IS NOT NULL AND (OLD.id IS DISTINCT FROM auth.uid()
     OR (to_jsonb(NEW) - 'name' - 'updated_at') IS DISTINCT FROM (to_jsonb(OLD) - 'name' - 'updated_at')) THEN
    PERFORM public.coo_admin_verified();
  END IF;
  IF NEW.email IS DISTINCT FROM OLD.email AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.id AND u.email IS NOT DISTINCT FROM NEW.email) THEN
    RAISE EXCEPTION 'Use the guarded email RPC' USING ERRCODE = '42501';
  END IF;
  IF NEW.module_access IS DISTINCT FROM OLD.module_access AND NEW.module_access IS NOT NULL
     AND (jsonb_typeof(NEW.module_access) <> 'object' OR octet_length(NEW.module_access::text) > 32768) THEN
    RAISE EXCEPTION 'bad_module_access' USING ERRCODE = '22023';
  END IF;
  IF (OLD.active IS TRUE AND NEW.active IS FALSE) OR NEW.role IS DISTINCT FROM OLD.role THEN
    DELETE FROM auth.sessions WHERE user_id = OLD.id;
  END IF;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION public.coo_profile_guard() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS coo_profile_guard ON public.profiles;
CREATE TRIGGER coo_profile_guard BEFORE UPDATE OR DELETE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.coo_profile_guard();
-- Inserts/deletes must use Auth provisioning and the guarded delete RPC.
REVOKE INSERT, DELETE ON public.profiles FROM PUBLIC, anon, authenticated;
-- Existing client uses the secured RPC for writes; direct grants would bypass MFA.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.sales_group_access FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.app_login_policy, public.login_verifications, public.user_avatars FROM PUBLIC, anon, authenticated;
-- Prevent direct audit forgery; existing audited maintenance RPCs are unchanged.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.audit_log FROM PUBLIC, anon, authenticated;

-- Never provision a privileged profile based on an inherited email allowlist.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $guard$
BEGIN
  INSERT INTO public.profiles(id,email,name,role,active)
  VALUES (NEW.id, NEW.email, coalesce(nullif(NEW.raw_user_meta_data->>'name',''), split_part(NEW.email,'@',1)), 'staff', false);
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
DO $trigger_check$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'auth.users'::regclass AND tgfoid = 'public.handle_new_user()'::regprocedure AND NOT tgisinternal AND tgenabled IN ('O','A')) THEN
    RAISE EXCEPTION 'COO Auth profile provisioning trigger missing';
  END IF;
END;
$trigger_check$;

CREATE OR REPLACE FUNCTION public.admin_create_user(p_email text, p_password text, p_name text, p_role text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := gen_random_uuid(); em text := lower(trim(p_email)); nm text := nullif(trim(coalesce(p_name,'')), '');
begin
  PERFORM public.coo_admin_verified();
  if em is null or length(em) > 254 or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
  if length(coalesce(p_password,'')) < 10 or octet_length(p_password) > 72 then raise exception 'weak_password'; end if;
  if p_role is null or p_role not in ('admin','staff','boss','sales') then raise exception 'bad_role'; end if;
  if exists (select 1 from auth.users where lower(email) = em) then raise exception 'email_exists'; end if;
  insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,email_change_token_new,email_change)
  values ('00000000-0000-0000-0000-000000000000',uid,'authenticated','authenticated',em,extensions.crypt(p_password,extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,jsonb_build_object('name',coalesce(nm,split_part(em,'@',1))),now(),now(),'','','','');
  insert into auth.identities(id,user_id,provider_id,provider,identity_data,last_sign_in_at,created_at,updated_at)
  values (gen_random_uuid(),uid,uid::text,'email',jsonb_build_object('sub',uid::text,'email',em,'email_verified',true,'phone_verified',false),now(),now(),now());
  update public.profiles set name = coalesce(nm,name), role = p_role, active = true where id = uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'profile_provision_failed'; END IF;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','insert',em,jsonb_build_object('role',p_role,'event','user_created'));
  return uid;
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_create_user(text,text,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_user(text,text,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_user(p_user uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare em text; act boolean; r text;
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  if p_user = auth.uid() then raise exception 'cannot_delete_self'; end if;
  select email, active, role into em, act, r from public.profiles where id = p_user FOR UPDATE; if em is null then raise exception 'no_user'; end if;
  if act is distinct from false then raise exception 'deactivate_first'; end if;
  insert into public.audit_log(user_name,tbl,action,row_key,old) values ((select name from public.profiles where id = auth.uid()),'users','delete',em,jsonb_build_object('role',r,'event','user_deleted'));
  delete from auth.users where id = p_user;
end; $function$;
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
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_target);
  if p_event is null or p_event not in ('view_as_start', 'view_as_end') then raise exception 'bad_event' using errcode = '22023'; end if;
  select p.email, p.role into target_email, target_role from public.profiles p where p.id = p_target;
  if not found then raise exception 'user_not_found' using errcode = 'P0002'; end if;
  if target_role = 'admin' or p_target = auth.uid() then raise exception 'user_not_previewable' using errcode = '42501'; end if;
  insert into public.audit_log(user_name, tbl, action, row_key, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', target_email,
      jsonb_build_object('event', p_event, 'role', target_role, 'target_id', p_target));
end;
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
  PERFORM public.coo_admin_verified();
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', p.id,
      'email_verified', v.email_verified_at is not null and lower(v.email) = lower(u.email), 'email_verified_at', v.email_verified_at,
      'phone', u.phone, 'phone_verified', u.phone_confirmed_at is not null,
      'has_2fa', exists (select 1 from auth.mfa_factors f where f.user_id = p.id and f.status = 'verified')))
    from public.profiles p join auth.users u on u.id = p.id left join public.login_verifications v on v.user_id = p.id
    where p.role = 'sales' and p.id not in ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid,'315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid,'3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid,'62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid,'84cab924-47d9-4030-874b-d08b091ed48c'::uuid,'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid,'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid)), '[]'::jsonb);
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_login_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_login_status() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_reset_login_verification(p_user uuid, p_what text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  if not exists (select 1 from public.profiles where id = p_user and role = 'sales') then raise exception 'not_sales_user'; end if;
  if p_what = 'email' then delete from public.login_verifications where user_id = p_user;
  elsif p_what = 'phone' then update auth.users set phone = null, phone_confirmed_at = null, phone_change = '', phone_change_token = '' where id = p_user;
  else raise exception 'bad_kind'; end if;
  DELETE FROM auth.sessions WHERE user_id = p_user;
  insert into public.audit_log(user_name, tbl, action, row_key, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', p_user::text, jsonb_build_object('event', 'login_verification_reset', 'what', p_what));
  return true;
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_reset_login_verification(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_login_verification(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_revoke_sessions(p_user uuid, p_session uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int; em text;
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  select email into em from public.profiles where id = p_user; if em is null then raise exception 'no_user'; end if;
  delete from auth.sessions where user_id = p_user and (p_session is null or id = p_session); get diagnostics n = row_count;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','force_logout','sessions',n));
  return n;
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_revoke_sessions(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_revoke_sessions(uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_avatar(p_user uuid, a text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare em text;
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user, false);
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
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_avatar(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_avatar(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_email(p_user uuid, p_email text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare em text := lower(btrim(p_email)); old text;
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  if em is null or length(em) > 254 or em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'bad_email'; end if;
  select email into old from public.profiles where id = p_user; if old is null then raise exception 'no_user'; end if;
  if exists (select 1 from auth.users where lower(email) = em and id <> p_user) then raise exception 'email_exists'; end if;
  update auth.users set email = em, updated_at = now() where id = p_user;
  update auth.identities set identity_data = identity_data || jsonb_build_object('email', em), updated_at = now() where user_id = p_user and provider = 'email';
  update public.profiles set email = em where id = p_user;
  delete from public.login_verifications where user_id = p_user;
  delete from auth.sessions where user_id = p_user;
  insert into public.audit_log(user_name,tbl,action,row_key,old,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('email',old),jsonb_build_object('email',em,'event','email_changed'));
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_email(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_email(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_password(p_user uuid, p_password text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare em text;
begin
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  if length(coalesce(p_password,'')) < 10 or octet_length(p_password) > 72 then raise exception 'weak_password'; end if;
  update auth.users set encrypted_password = extensions.crypt(p_password,extensions.gen_salt('bf')), updated_at = now() where id = p_user returning email into em;
  if em is null then raise exception 'no_user'; end if;
  delete from auth.sessions where user_id = p_user;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','password_reset'));
end; $function$;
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
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_user);
  PERFORM 1 FROM public.profiles WHERE id = p_user AND role = 'sales' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_sales_user'; END IF;
  if cardinality(p_groups) > 1000 then raise exception 'too_many_groups'; end if;
  if coalesce(btrim(p_company), '') = '' or length(p_company) > 250 then raise exception 'bad_company'; end if;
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
end; $function$;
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
  PERFORM public.coo_admin_verified(); PERFORM public.coo_admin_target(p_target);
  select pr.sales_person_id, pr.role into person, trole from public.profiles pr where pr.id = p_target;
  IF NOT FOUND OR trole = 'admin' OR p_target = auth.uid() THEN RAISE EXCEPTION 'user_not_previewable' USING ERRCODE = '42501'; END IF;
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
end; $function$;
REVOKE EXECUTE ON FUNCTION public.admin_view_as_scope(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_view_as_scope(uuid) TO authenticated;


create or replace function public.admin_user_security() returns table(user_id uuid, has_2fa boolean, sessions int, last_active timestamptz, last_sign_in_at timestamptz)
language plpgsql security definer set search_path = '' as $$
begin
  PERFORM public.coo_admin_verified();
  return query select p.id,
    exists (select 1 from auth.mfa_factors f where f.user_id = p.id and f.status = 'verified'),
    (select count(*)::int from auth.sessions s where s.user_id = p.id and (s.not_after is null or s.not_after > now())),
    (select max(coalesce(s.refreshed_at, s.updated_at, s.created_at)) from auth.sessions s where s.user_id = p.id),
    u.last_sign_in_at
  from public.profiles p left join auth.users u on u.id = p.id
  where p.id NOT IN ('1409e217-2b38-415e-a9e9-92d750f0687a'::uuid, '315ad8a5-618c-43b4-a954-56cabc3ad36d'::uuid, '3b5a4445-ff1a-4844-aedd-34052a5ed169'::uuid, '62e81850-63ef-4c3a-b9c3-a10f0aff7373'::uuid, '84cab924-47d9-4030-874b-d08b091ed48c'::uuid, 'adb58a55-72e2-4e41-97f7-0b7189a6b0ed'::uuid, 'c7544c2b-ca72-48f7-a2ba-2dc230c9f044'::uuid);
end; $$;
REVOKE EXECUTE ON FUNCTION public.admin_user_security() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_user_security() TO authenticated;

create or replace function public.admin_sessions(p_user uuid) returns table(id uuid, created_at timestamptz, last_seen timestamptz, user_agent text, ip text, aal text, mine boolean)
language plpgsql security definer set search_path = '' as $$
begin
  PERFORM public.coo_admin_verified();
  PERFORM public.coo_admin_target(p_user, false);
  return query select s.id, s.created_at, coalesce(s.refreshed_at, s.updated_at, s.created_at), s.user_agent, host(s.ip), s.aal::text,
                      (s.id::text = auth.jwt()->>'session_id')
    from auth.sessions s where s.user_id = p_user and (s.not_after is null or s.not_after > now()) order by 3 desc;
end; $$;
REVOKE EXECUTE ON FUNCTION public.admin_sessions(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_sessions(uuid) TO authenticated;

create or replace function public.admin_reset_2fa(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare em text;
begin
  PERFORM public.coo_admin_verified();
  PERFORM public.coo_admin_target(p_user);
  select email into em from public.profiles where id = p_user; if em is null then raise exception 'no_user'; end if;
  delete from auth.mfa_factors where user_id = p_user;
  delete from auth.sessions where user_id = p_user;
  insert into public.audit_log(user_name,tbl,action,row_key,new) values ((select name from public.profiles where id = auth.uid()),'users','update',em,jsonb_build_object('event','2fa_reset'));
end; $$;
REVOKE EXECUTE ON FUNCTION public.admin_reset_2fa(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_2fa(uuid) TO authenticated;

create or replace function public.admin_set_module_access(target_id uuid, config jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare previous jsonb;
begin
  PERFORM public.coo_admin_verified();
  PERFORM public.coo_admin_target(target_id);
  select p.module_access into previous from public.profiles p where p.id = target_id and p.role <> 'admin' for update;
  if not found then raise exception 'user_not_configurable'; end if;
  if config is not null and (jsonb_typeof(config) <> 'object' or octet_length(config::text) > 32768) then raise exception 'bad_module_access' using errcode = '22023'; end if;
  if previous is not distinct from config then return; end if;
  update public.profiles set module_access = config where id = target_id;
  insert into public.audit_log(user_name, tbl, action, row_key, old, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', target_id::text,
      jsonb_build_object('module_access',previous), jsonb_build_object('module_access',config,'event','module_access_changed'));
end;
$$;
REVOKE EXECUTE ON FUNCTION public.admin_set_module_access(uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_module_access(uuid,jsonb) TO authenticated;

create or replace function public.admin_set_login_policy(p_email boolean, p_phone boolean, p_2fa boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare before jsonb; after jsonb;
begin
  PERFORM public.coo_admin_verified();
  IF p_email IS NULL OR p_phone IS NULL OR p_2fa IS NULL THEN RAISE EXCEPTION 'bad_login_policy' USING ERRCODE = '22023'; END IF;
  select jsonb_build_object('sales_email', sales_email, 'sales_phone', sales_phone, 'sales_2fa', sales_2fa) into before from public.app_login_policy where id = 1;
  insert into public.app_login_policy(id, sales_email, sales_phone, sales_2fa, updated_by, updated_at)
    values (1, coalesce(p_email, false), coalesce(p_phone, false), coalesce(p_2fa, false), (select name from public.profiles where id = auth.uid()), now())
    on conflict (id) do update set sales_email = excluded.sales_email, sales_phone = excluded.sales_phone, sales_2fa = excluded.sales_2fa,
      updated_by = excluded.updated_by, updated_at = now();
  after := jsonb_build_object('sales_email', coalesce(p_email, false), 'sales_phone', coalesce(p_phone, false), 'sales_2fa', coalesce(p_2fa, false));
  insert into public.audit_log(user_name, tbl, action, row_key, old, new)
    values ((select name from public.profiles where id = auth.uid()), 'users', 'update', 'login_policy', before, after || jsonb_build_object('event', 'login_policy_changed'));
  return after;
end; $$;
REVOKE EXECUTE ON FUNCTION public.admin_set_login_policy(boolean,boolean,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_login_policy(boolean,boolean,boolean) TO authenticated;

-- Verify grants before commit (permission metadata only, no Auth data changes).
DO $$
DECLARE f record; checked integer := 0;
BEGIN
 FOR f IN SELECT p.oid FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname IN ('admin_create_user','admin_delete_user','admin_log_view_as','admin_login_status','admin_reset_login_verification','admin_revoke_sessions','admin_set_avatar','admin_set_email','admin_set_password','admin_set_sales_groups','admin_view_as_scope','admin_user_security','admin_sessions','admin_reset_2fa','admin_set_module_access','admin_set_login_policy')
 LOOP
  checked := checked + 1;
  IF NOT has_function_privilege('authenticated',f.oid,'EXECUTE') OR has_function_privilege('anon',f.oid,'EXECUTE') THEN
   RAISE EXCEPTION 'COO RPC grant verification failed';
  END IF;
 END LOOP;
 IF checked <> 16 THEN RAISE EXCEPTION 'Unexpected COO RPC signature count: %', checked; END IF;
END; $$;
NOTIFY pgrst, 'reload schema';
COMMIT;
