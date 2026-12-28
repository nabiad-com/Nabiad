\set ON_ERROR_STOP on
do $$
begin
  if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='coo_mfg' and c.relkind='r' and c.relrowsecurity) <> 12 then raise exception 'RLS table coverage failed'; end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='coo_mfg' and c.relkind='r' and (has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'unexpected direct table grants'; end if;
  if has_schema_privilege('authenticated','coo_mfg','USAGE') or has_schema_privilege('anon','coo_mfg','USAGE') then raise exception 'unexpected schema privileges'; end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='coo_mfg' and has_function_privilege('authenticated',p.oid,'EXECUTE')) then raise exception 'private function exposed'; end if;
  if (select count(*) from coo_mfg.audit where operation in ('insert','update')) <> (select rev from coo_mfg.revision) then raise exception 'audit and revision mismatch'; end if;
  if not exists(select 1 from coo_mfg.audit where row_id='F-BROWSER' and operation='update' and after_data->>'name'='Browser updated factory') then raise exception 'browser update not audited'; end if;
  raise notice 'PASS: 12 RLS tables, no direct grants or helper exposure, transactional audit parity and browser audit';
end $$;
