-- Synthetic-only minimal analog of repository schema and Supabase Auth tables.
-- Never run outside the disposable CI container. Does NOT emulate GoTrue or JWT verification.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() <> 'coo_admin_fixture' THEN RAISE EXCEPTION 'wrong fixture database'; END IF; END $$;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA extensions;
CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
CREATE SCHEMA fixture;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public,auth,fixture TO anon,authenticated;

CREATE TABLE auth.users (
  id uuid PRIMARY KEY, instance_id uuid, aud text, role text,
  email text NOT NULL, encrypted_password text, email_confirmed_at timestamptz,
  raw_app_meta_data jsonb, raw_user_meta_data jsonb, created_at timestamptz, updated_at timestamptz,
  confirmation_token text, recovery_token text, email_change_token_new text, email_change text,
  phone text, phone_confirmed_at timestamptz, phone_change text,phone_change_token text,last_sign_in_at timestamptz
);
CREATE UNIQUE INDEX fixture_email_unique ON auth.users(lower(email));
CREATE TABLE auth.identities (
  id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  provider_id text NOT NULL, provider text NOT NULL, identity_data jsonb NOT NULL,
  last_sign_in_at timestamptz,created_at timestamptz,updated_at timestamptz, UNIQUE(provider_id,provider)
);
CREATE TABLE auth.sessions (
  id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  aal text,not_after timestamptz,created_at timestamptz DEFAULT now(),updated_at timestamptz,
  refreshed_at timestamptz,user_agent text,ip inet
);
CREATE TABLE auth.mfa_factors (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,status text);
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb) $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE SET search_path='' AS $$ SELECT (auth.jwt()->>'sub')::uuid $$;
CREATE TABLE public.dist_asms(id uuid PRIMARY KEY,name text NOT NULL,level text);
CREATE TABLE public.profiles (
 id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,email text,name text,
 role text NOT NULL DEFAULT 'staff' CHECK(role IN ('admin','staff','boss','sales')),
 active boolean NOT NULL DEFAULT true, module_access jsonb,sales_person_id uuid REFERENCES public.dist_asms(id),updated_at timestamptz DEFAULT now(), edit_days integer DEFAULT 0 CHECK(edit_days BETWEEN 0 AND 7)
);
CREATE FUNCTION public.handle_new_user() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$ BEGIN INSERT INTO public.profiles(id,email,name,role,active) VALUES(NEW.id,NEW.email,'Fixture','staff',false); RETURN NEW; END $$;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();
-- Reproduce the repository's inherited profile/RLS semantics, not a claim about live catalog state.
CREATE FUNCTION public.my_role() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT p.role FROM public.profiles p WHERE p.id=auth.uid() AND p.active
 AND (NOT EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=p.id AND f.status='verified') OR coalesce(auth.jwt()->>'aal','aal1')='aal2')
 AND (auth.jwt()->>'session_id' IS NULL OR EXISTS (SELECT 1 FROM auth.sessions s WHERE s.id=(auth.jwt()->>'session_id')::uuid))
$$;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_prof_read ON public.profiles FOR SELECT TO authenticated USING (id=auth.uid() OR public.my_role() IS NOT NULL);
CREATE POLICY p_prof_admin ON public.profiles FOR ALL TO authenticated USING (public.my_role()='admin') WITH CHECK (public.my_role()='admin');
CREATE TABLE public.audit_log (id bigserial PRIMARY KEY,at timestamptz DEFAULT now(),user_id uuid DEFAULT auth.uid(),user_name text,tbl text,action text,row_key text,old jsonb,new jsonb);
ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_audit_read ON public.audit_log FOR SELECT TO authenticated USING (public.my_role() IN ('admin','boss'));
-- Deliberately broad legacy ACLs; candidate must narrow them.
GRANT SELECT,INSERT,UPDATE,DELETE ON public.profiles,public.audit_log TO authenticated;
CREATE FUNCTION public.fixture_audit_profile() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$ BEGIN
 INSERT INTO public.audit_log(tbl,action,row_key,old,new) VALUES('profiles',lower(TG_OP),OLD.id::text,to_jsonb(OLD),CASE WHEN TG_OP='UPDATE' THEN to_jsonb(NEW) END); RETURN NULL; END $$;
CREATE TRIGGER audit_profiles AFTER UPDATE OR DELETE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.fixture_audit_profile();
CREATE TABLE public.sales_group_access (user_id uuid REFERENCES public.profiles(id) ON DELETE CASCADE,company text,grp text,created_by text,created_at timestamptz DEFAULT now(),PRIMARY KEY(user_id,company,grp));
ALTER TABLE public.sales_group_access ENABLE ROW LEVEL SECURITY;
CREATE POLICY sga_admin ON public.sales_group_access FOR ALL TO authenticated USING(public.my_role()='admin') WITH CHECK(public.my_role()='admin');
CREATE POLICY sga_read ON public.sales_group_access FOR SELECT TO authenticated USING(user_id=auth.uid() OR public.my_role() IN ('admin','boss'));
CREATE TABLE public.login_verifications(user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,email text,email_verified_at timestamptz,updated_at timestamptz DEFAULT now());
CREATE TABLE public.app_login_policy(id int PRIMARY KEY CHECK(id=1),sales_email boolean NOT NULL DEFAULT false,sales_phone boolean NOT NULL DEFAULT false,sales_2fa boolean NOT NULL DEFAULT false,updated_by text,updated_at timestamptz DEFAULT now());
INSERT INTO public.app_login_policy(id) VALUES(1);
CREATE TABLE public.user_avatars(user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,img text NOT NULL CHECK(length(img)<=150000),updated_at timestamptz DEFAULT now());
ALTER TABLE public.login_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_login_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_avatars ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.sales_group_access,public.login_verifications,public.app_login_policy,public.user_avatars TO authenticated;
CREATE FUNCTION public.sales_party_ids_of(uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path='' AS $$ SELECT NULL::uuid WHERE false $$;
CREATE FUNCTION public.sales_party_ids(uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path='' AS $$ SELECT NULL::uuid WHERE false $$;
CREATE FUNCTION public.sales_team_ids(uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path='' AS $$ SELECT $1 $$;
-- Restrictive business reference models preservation of previously posted accounting rows.
CREATE TABLE public.fixture_accounting_ref(id int PRIMARY KEY,user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT);

-- Identity anchors are deliberately fictional. Only the prepared copy of the migration sees them.
INSERT INTO auth.users(id,email) SELECT ('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
 CASE WHEN n=1 THEN 'owner@example.test' ELSE 'locked'||n||'@example.test' END FROM generate_series(1,8) n;
UPDATE public.profiles SET role='admin',active=true WHERE id='10000000-0000-4000-8000-000000000001';
INSERT INTO auth.users(id,email) SELECT ('20000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,'synthetic'||n||'@example.test' FROM generate_series(1,6) n;
UPDATE public.profiles SET role=CASE right(id::text,1) WHEN '1' THEN 'staff' WHEN '2' THEN 'boss' WHEN '3' THEN 'sales' WHEN '4' THEN 'admin' ELSE 'staff' END,active=right(id::text,1) NOT IN ('5','6') WHERE id::text LIKE '20000000-%';
INSERT INTO public.fixture_accounting_ref VALUES(1,'20000000-0000-4000-8000-000000000006');
INSERT INTO auth.mfa_factors(user_id,status) VALUES ('10000000-0000-4000-8000-000000000001','verified'),('20000000-0000-4000-8000-000000000004','verified');
INSERT INTO auth.sessions(id,user_id,aal,not_after) VALUES
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','aal2',now()+interval '1 hour'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','aal1',now()+interval '1 hour'),
 ('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','aal2',now()-interval '1 hour'),
 ('30000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000001','aal2',now()+interval '1 hour'),
 ('30000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000004','aal2',now()+interval '1 hour'),
 ('30000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000002','aal2',now()+interval '1 hour');
-- Expose test assertions to fixture roles only. These are intentionally invoker-rights.
CREATE FUNCTION fixture.ok(condition boolean,label text) RETURNS void LANGUAGE plpgsql SET search_path='' AS $$ BEGIN IF condition IS DISTINCT FROM true THEN RAISE EXCEPTION 'assertion failed: %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;
CREATE FUNCTION fixture.denied(stmt text, expected text, label text) RETURNS void LANGUAGE plpgsql SET search_path='' AS $$ BEGIN
 BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN IF SQLSTATE=expected THEN RAISE NOTICE 'PASS %',label; RETURN; END IF; RAISE; END;
 RAISE EXCEPTION 'unexpected success: %',label; END $$;
CREATE FUNCTION fixture.claim(subject uuid,session uuid,aal text) RETURNS void LANGUAGE plpgsql SET search_path='' AS $claim$ BEGIN PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',subject,'session_id',session,'aal',aal)::text,false); END; $claim$;
-- Explicit untrusted role grants for calling the invoker assertions.
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA fixture TO anon,authenticated;
