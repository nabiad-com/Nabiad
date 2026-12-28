-- MFG-01: UNAPPLIED COO-only proposal. Never run on the original or production DB
-- without separate owner approval, schema inspection, backup, and staged acceptance.
-- Prerequisites: Supabase auth.uid/jwt, auth.sessions, auth.mfa_factors, public.profiles.
begin;

create schema coo_mfg;
revoke all on schema coo_mfg from public, anon, authenticated, service_role;
create domain coo_mfg.code as text check (value ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$');
create domain coo_mfg.description as text check (length(btrim(value)) between 1 and 100);
create domain coo_mfg.amount as numeric(18,4) check (value >= 0 and value <= 9999999999999.9999);
create table coo_mfg.revision (singleton boolean primary key default true check(singleton), rev bigint not null default 0 check(rev >= 0));
insert into coo_mfg.revision(singleton) values(true);
create table coo_mfg.access (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  can_read boolean not null, can_write boolean not null,
  check(not can_write or can_read)
);
create table coo_mfg.factories (
  id coo_mfg.code primary key, name coo_mfg.description not null, location coo_mfg.description not null,
  status text not null check(status in ('Active','Inactive'))
);
create table coo_mfg.lines (
  id coo_mfg.code primary key, name coo_mfg.description not null, factory coo_mfg.code not null references coo_mfg.factories(id),
  product text not null check(product in ('Mosquito Coil','Washing Powder','Other')),
  capacity coo_mfg.amount not null check(capacity > 0), status text not null check(status in ('Active','Inactive'))
);
create table coo_mfg.warehouses (
  id coo_mfg.code primary key, name coo_mfg.description not null, factory coo_mfg.code not null references coo_mfg.factories(id),
  type text not null check(type in ('Raw material','Finished goods')), status text not null check(status in ('Active','Inactive'))
);
create table coo_mfg.materials (
  id coo_mfg.code primary key, name coo_mfg.description not null, warehouse coo_mfg.code not null references coo_mfg.warehouses(id),
  uom text not null check(uom in ('kg','pcs','litre','pack','box')),
  opening coo_mfg.amount not null, rate coo_mfg.amount not null, reorder coo_mfg.amount not null
);
create table coo_mfg.boms (
  id coo_mfg.code primary key, line coo_mfg.code not null references coo_mfg.lines(id), version coo_mfg.code not null,
  output coo_mfg.amount not null check(output > 0), uom text not null check(uom in ('kg','pcs','litre','pack','box')),
  status text not null check(status in ('Draft','Released')), unique(line,version)
);
create table coo_mfg.bom_components (
  bom coo_mfg.code not null references coo_mfg.boms(id), material coo_mfg.code not null references coo_mfg.materials(id),
  qty coo_mfg.amount not null check(qty > 0), primary key(bom,material)
);
create table coo_mfg.orders (
  id coo_mfg.code primary key, bom coo_mfg.code not null references coo_mfg.boms(id),
  date date not null check(date between '2000-01-01' and '2100-12-31'),
  planned coo_mfg.amount not null check(planned > 0), actual coo_mfg.amount not null,
  labor coo_mfg.amount not null, overhead coo_mfg.amount not null,
  status text not null check(status in ('Draft','Released','In progress','Completed')),
  check(actual <= planned)
);
create table coo_mfg.consumption (
  id coo_mfg.code primary key, "order" coo_mfg.code not null references coo_mfg.orders(id),
  material coo_mfg.code not null references coo_mfg.materials(id), qty coo_mfg.amount not null check(qty > 0),
  rate coo_mfg.amount not null
);
create table coo_mfg.wastage (
  id coo_mfg.code primary key, consumption coo_mfg.code not null references coo_mfg.consumption(id),
  qty coo_mfg.amount not null check(qty > 0), reason coo_mfg.description not null
);
create table coo_mfg.audit (
  id bigint generated always as identity primary key, actor uuid not null, at timestamptz not null default clock_timestamp(),
  entity text not null, row_id text not null, operation text not null check(operation in ('insert','update','access')),
  before_data jsonb, after_data jsonb not null
);
create index mfg_consumption_material_idx on coo_mfg.consumption(material);
create index mfg_consumption_order_idx on coo_mfg.consumption("order");
create index mfg_wastage_issue_idx on coo_mfg.wastage(consumption);
create index mfg_order_bom_idx on coo_mfg.orders(bom);
create index mfg_bom_component_material_idx on coo_mfg.bom_components(material);
-- No direct PostgREST CRUD or table grants. RLS has no client policies; the
-- schema owner runs the narrowly scoped, guarded RPCs below.
do $$
declare n text;
begin
  foreach n in array array['revision','access','factories','lines','warehouses','materials','boms','bom_components','orders','consumption','wastage','audit']
  loop
    execute format('alter table coo_mfg.%I enable row level security',n);
    execute format('revoke all on coo_mfg.%I from public, anon, authenticated, service_role',n);
  end loop;
end $$;
revoke all on all sequences in schema coo_mfg from public, anon, authenticated, service_role;

-- Authenticated JWT alone is insufficient: the actual active profile and
-- owned, unexpired session are required. Admin/boss (and staff with MFA)
-- require a verified TOTP factor and aal2, independent of inherited my_role().
create function coo_mfg.actor_role() returns text
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := auth.uid(); sid text := auth.jwt()->>'session_id'; r text;
  verified boolean;
begin
  if uid is null or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then return null; end if;
  if not exists (select 1 from auth.sessions s where s.id=sid::uuid and s.user_id=uid and (s.not_after is null or s.not_after>now())) then return null; end if;
  if not exists(select 1 from auth.users u where u.id=uid and (u.banned_until is null or u.banned_until<=now())) then return null; end if;
  select p.role into r from public.profiles p where p.id=uid and p.active;
  if r is null or r not in ('admin','staff','boss') then return null; end if;
  select exists(select 1 from auth.mfa_factors f where f.user_id=uid and f.status::text='verified') into verified;
  if (r in ('admin','boss') and not verified) or ((verified or r in ('admin','boss')) and coalesce(auth.jwt()->>'aal','aal1') <> 'aal2') then return null; end if;
  return r;
end $$;
create function coo_mfg.allowed(p_write boolean) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare r text := coo_mfg.actor_role();
begin
  if r='admin' then return true; end if;
  if r='boss' then return not p_write; end if;
  if r='staff' then return coalesce((select case when p_write then a.can_write else a.can_read end from coo_mfg.access a where a.user_id=auth.uid()),false); end if;
  return false;
end $$;
create function coo_mfg.require_access(p_write boolean) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not coo_mfg.allowed(p_write) then raise exception 'manufacturing_access_denied' using errcode='42501'; end if;
end $$;
-- Only exact fields, strict JSON types, bounded inputs. No dynamic user SQL.
create function coo_mfg.validate_json(p_row jsonb, p_text text[], p_number text[], p_extra text[] default '{}') returns void
language plpgsql immutable set search_path = '' as $$
declare k text; q numeric;
begin
  if p_row is null or jsonb_typeof(p_row)<>'object' or pg_column_size(p_row)>65536 then raise exception 'invalid_record'; end if;
  if not (p_row ?& (p_text||p_number||p_extra)) or (p_row - (p_text||p_number||p_extra)) <> '{}'::jsonb then raise exception 'invalid_fields'; end if;
  foreach k in array p_text loop
    if jsonb_typeof(p_row->k)<>'string' or length(btrim(p_row->>k)) not between 1 and 100 then raise exception 'invalid_text: %', k; end if;
  end loop;
  foreach k in array p_number loop
    if jsonb_typeof(p_row->k)<>'number' then raise exception 'invalid_number: %', k; end if;
    q := (p_row->>k)::numeric;
    if q<0 or q>9999999999999.9999 or scale(q)>4 then raise exception 'invalid_quantity: %', k; end if;
  end loop;
end $$;
-- Called only within guarded RPCs. Complete JSON is returned in a consistent
-- statement snapshot. The UI never sends the complete dataset back.
create function coo_mfg.data() returns jsonb
language sql stable set search_path = '' as $$
select jsonb_build_object(
  'factories',coalesce((select jsonb_agg(to_jsonb(f) order by f.id) from coo_mfg.factories f),'[]'::jsonb),
  'lines',coalesce((select jsonb_agg(to_jsonb(l) order by l.id) from coo_mfg.lines l),'[]'::jsonb),
  'warehouses',coalesce((select jsonb_agg(to_jsonb(w) order by w.id) from coo_mfg.warehouses w),'[]'::jsonb),
  'materials',coalesce((select jsonb_agg(to_jsonb(m) order by m.id) from coo_mfg.materials m),'[]'::jsonb),
  'boms',coalesce((select jsonb_agg(to_jsonb(b)||jsonb_build_object('components',
    coalesce((select jsonb_agg(jsonb_build_object('material',c.material,'qty',c.qty) order by c.material) from coo_mfg.bom_components c where c.bom=b.id),'[]'::jsonb)) order by b.id) from coo_mfg.boms b),'[]'::jsonb),
  'orders',coalesce((select jsonb_agg(to_jsonb(o) order by o.id) from coo_mfg.orders o),'[]'::jsonb),
  'consumption',coalesce((select jsonb_agg(to_jsonb(c) order by c.id) from coo_mfg.consumption c),'[]'::jsonb),
  'wastage',coalesce((select jsonb_agg(to_jsonb(w) order by w.id) from coo_mfg.wastage w),'[]'::jsonb),
  -- Authoritative decimal batch costs, serialized as strings to avoid JS float
  -- rounding. Waste is part of already issued material, never a second charge.
  'costing',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,
    'material',round(x.material,2)::text,'waste',round(x.waste,2)::text,
    'labor',round(o.labor,2)::text,'overhead',round(o.overhead,2)::text,
    'total',round(x.material+o.labor+o.overhead,2)::text,
    'unit',case when o.actual>0 then round((x.material+o.labor+o.overhead)/o.actual,2)::text else null end) order by o.id)
    from coo_mfg.orders o cross join lateral (
      select coalesce(sum(c.qty*c.rate),0) as material,
        coalesce(sum(c.rate*coalesce((select sum(w.qty) from coo_mfg.wastage w where w.consumption=c.id),0)),0) as waste
      from coo_mfg.consumption c where c."order"=o.id
    ) x),'[]'::jsonb)
)
$$;
create function public.coo_mfg_snapshot() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform coo_mfg.require_access(false);
  return jsonb_build_object('revision',(select rev from coo_mfg.revision), 'can_write',coo_mfg.allowed(true),
    'can_manage_access',coo_mfg.actor_role()='admin','data',coo_mfg.data());
end $$;
-- Global write mutex plus expected revision: concurrent requests are serialized;
-- a stale client cannot overwrite changes or over-issue stock. All mutations,
-- relationships and audit inserts take place in a single DB transaction.
create function public.coo_mfg_save(p_kind text,p_row jsonb,p_expected_revision bigint,p_is_edit boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare rev_now bigint; rid coo_mfg.code; old jsonb; comp jsonb; old_order text; old_status text; old_bom text; current_rate numeric;
  result jsonb;
begin
  perform coo_mfg.require_access(true);
  if p_kind is null or p_kind not in ('factories','lines','warehouses','materials','boms','orders','consumption','wastage') or p_is_edit is null then raise exception 'invalid_entity'; end if;
  select rev into rev_now from coo_mfg.revision where singleton for update;
  -- Recheck after waiting on another writer / permission revocation.
  perform coo_mfg.require_access(true);
  if p_expected_revision is distinct from rev_now then raise exception 'manufacturing_stale_revision' using errcode='40001'; end if;
  if p_kind='factories' then perform coo_mfg.validate_json(p_row,array['id','name','location','status'],'{}');
  elsif p_kind='lines' then perform coo_mfg.validate_json(p_row,array['id','name','factory','product','status'],array['capacity']);
  elsif p_kind='warehouses' then perform coo_mfg.validate_json(p_row,array['id','name','factory','type','status'],'{}');
  elsif p_kind='materials' then perform coo_mfg.validate_json(p_row,array['id','name','warehouse','uom'],array['opening','rate','reorder']);
  elsif p_kind='boms' then perform coo_mfg.validate_json(p_row,array['id','line','version','uom','status'],array['output'],array['components']);
  elsif p_kind='orders' then perform coo_mfg.validate_json(p_row,array['id','bom','date','status'],array['planned','actual','labor','overhead']);
  elsif p_kind='consumption' then perform coo_mfg.validate_json(p_row,array['id','order','material'],array['qty','rate']);
  else perform coo_mfg.validate_json(p_row,array['id','consumption','reason'],array['qty']);
  end if;
  rid := (p_row->>'id')::coo_mfg.code;
  if rid is null then raise exception 'invalid_id'; end if;
  select x into old from jsonb_array_elements(coo_mfg.data()->p_kind) x where x->>'id'=rid;
  if p_is_edit and old is null then raise exception 'manufacturing_record_missing'; end if;
  if not p_is_edit and old is not null then raise exception 'duplicate_id'; end if;
  if p_kind='factories' then
    insert into coo_mfg.factories values(rid,p_row->>'name',p_row->>'location',p_row->>'status')
    on conflict(id) do update set name=excluded.name, location=excluded.location,status=excluded.status;
  elsif p_kind='lines' then
    if p_is_edit and ((old->>'factory') is distinct from (p_row->>'factory') or (old->>'product') is distinct from (p_row->>'product'))
       and exists(select 1 from coo_mfg.boms b where b.line=rid) then raise exception 'referenced_line_locked'; end if;
    insert into coo_mfg.lines values(rid,p_row->>'name',p_row->>'factory',p_row->>'product',(p_row->>'capacity')::numeric,p_row->>'status')
    on conflict(id) do update set name=excluded.name,factory=excluded.factory,product=excluded.product,capacity=excluded.capacity,status=excluded.status;
  elsif p_kind='warehouses' then
    if p_is_edit and ((old->>'factory') is distinct from (p_row->>'factory') or (old->>'type') is distinct from (p_row->>'type'))
       and exists(select 1 from coo_mfg.materials m where m.warehouse=rid) then raise exception 'referenced_warehouse_locked'; end if;
    insert into coo_mfg.warehouses values(rid,p_row->>'name',p_row->>'factory',p_row->>'type',p_row->>'status')
    on conflict(id) do update set name=excluded.name,factory=excluded.factory,type=excluded.type,status=excluded.status;
  elsif p_kind='materials' then
    if not exists(select 1 from coo_mfg.warehouses w where w.id=p_row->>'warehouse' and w.type='Raw material') then raise exception 'raw_material_warehouse_required'; end if;
    if p_is_edit and ((old->>'warehouse') is distinct from (p_row->>'warehouse') or (old->>'uom') is distinct from (p_row->>'uom'))
       and exists(select 1 from coo_mfg.bom_components c where c.material=rid) then raise exception 'referenced_material_locked'; end if;
    insert into coo_mfg.materials values(rid,p_row->>'name',p_row->>'warehouse',p_row->>'uom',(p_row->>'opening')::numeric,(p_row->>'rate')::numeric,(p_row->>'reorder')::numeric)
    on conflict(id) do update set name=excluded.name,warehouse=excluded.warehouse,uom=excluded.uom,opening=excluded.opening,rate=excluded.rate,reorder=excluded.reorder;
  elsif p_kind='boms' then
    if exists(select 1 from coo_mfg.orders o where o.bom=rid) then raise exception 'referenced_bom_locked'; end if;
    if jsonb_typeof(p_row->'components')<>'array' then raise exception 'invalid_components'; end if;
    if jsonb_array_length(p_row->'components') not between 1 and 100 then raise exception 'invalid_components'; end if;
    insert into coo_mfg.boms values(rid,p_row->>'line',p_row->>'version',(p_row->>'output')::numeric,p_row->>'uom',p_row->>'status')
    on conflict(id) do update set line=excluded.line,version=excluded.version,output=excluded.output,uom=excluded.uom,status=excluded.status;
    delete from coo_mfg.bom_components where bom=rid;
    for comp in select * from jsonb_array_elements(p_row->'components') loop
      perform coo_mfg.validate_json(comp,array['material'],array['qty']);
      insert into coo_mfg.bom_components values(rid,comp->>'material',(comp->>'qty')::numeric);
    end loop;
  elsif p_kind='orders' then
    if not exists(select 1 from coo_mfg.boms b join coo_mfg.lines l on l.id=b.line join coo_mfg.factories f on f.id=l.factory
       where b.id=p_row->>'bom' and b.status='Released' and (p_is_edit or (l.status='Active' and f.status='Active'))) then raise exception 'released_active_bom_required'; end if;
    old_status:=old->>'status'; old_bom:=old->>'bom';
    if old_status='Completed' then raise exception 'completed_order_locked'; end if;
    if not p_is_edit and p_row->>'status' not in ('Draft','Released') then raise exception 'invalid_initial_status'; end if;
    if p_is_edit and not (case old_status when 'Draft' then p_row->>'status' in ('Draft','Released')
      when 'Released' then p_row->>'status' in ('Released','In progress','Completed')
      when 'In progress' then p_row->>'status' in ('In progress','Completed') else false end) then raise exception 'invalid_status_transition'; end if;
    if p_is_edit and exists(select 1 from coo_mfg.consumption c where c."order"=rid) and old_bom is distinct from p_row->>'bom' then raise exception 'issued_order_bom_locked'; end if;
    if p_row->>'status' <> 'Completed' and (p_row->>'actual')::numeric <> 0 then raise exception 'good_output_requires_completion'; end if;
    insert into coo_mfg.orders values(rid,p_row->>'bom',(p_row->>'date')::date,(p_row->>'planned')::numeric,(p_row->>'actual')::numeric,(p_row->>'labor')::numeric,(p_row->>'overhead')::numeric,p_row->>'status')
    on conflict(id) do update set bom=excluded.bom,date=excluded.date,planned=excluded.planned,actual=excluded.actual,labor=excluded.labor,overhead=excluded.overhead,status=excluded.status;
  elsif p_kind='consumption' then
    if p_is_edit and ((old->>'order') is distinct from (p_row->>'order') or (old->>'material') is distinct from (p_row->>'material')) then raise exception 'issue_reference_locked'; end if;
    if not exists(select 1 from coo_mfg.orders o join coo_mfg.bom_components b on b.bom=o.bom and b.material=p_row->>'material' where o.id=p_row->>'order' and o.status in ('Released','In progress')) then raise exception 'order_or_material_not_issuable'; end if;
    select rate into current_rate from coo_mfg.materials where id=p_row->>'material';
    if p_is_edit then current_rate:=(old->>'rate')::numeric; end if;
    if (p_row->>'rate')::numeric is distinct from current_rate then raise exception 'issue_rate_must_match_snapshot'; end if;
    insert into coo_mfg.consumption values(rid,p_row->>'order',p_row->>'material',(p_row->>'qty')::numeric,current_rate)
    on conflict(id) do update set qty=excluded.qty;
  else
    if p_is_edit and (old->>'consumption') is distinct from (p_row->>'consumption') then raise exception 'waste_reference_locked'; end if;
    if not exists(select 1 from coo_mfg.consumption c join coo_mfg.orders o on o.id=c."order" where c.id=p_row->>'consumption' and o.status in ('Released','In progress')) then raise exception 'completed_or_invalid_waste_issue'; end if;
    insert into coo_mfg.wastage values(rid,p_row->>'consumption',(p_row->>'qty')::numeric,p_row->>'reason')
    on conflict(id) do update set qty=excluded.qty,reason=excluded.reason;
  end if;
  -- Cross-row integrity is checked after the proposed mutation; any exception
  -- rolls back the mutation, component changes, revision, and audit.
  if exists(select 1 from coo_mfg.bom_components c join coo_mfg.boms b on b.id=c.bom join coo_mfg.lines l on l.id=b.line join coo_mfg.materials m on m.id=c.material join coo_mfg.warehouses w on w.id=m.warehouse where l.factory<>w.factory or w.type<>'Raw material') then raise exception 'cross_factory_bom'; end if;
  if exists(select 1 from coo_mfg.materials m where m.opening < coalesce((select sum(c.qty) from coo_mfg.consumption c where c.material=m.id),0)) then raise exception 'insufficient_stock'; end if;
  if exists(select 1 from coo_mfg.consumption c where c.qty < coalesce((select sum(w.qty) from coo_mfg.wastage w where w.consumption=c.id),0)) then raise exception 'waste_exceeds_issue'; end if;
  if exists(select 1 from coo_mfg.orders o join coo_mfg.boms b on b.id=o.bom where o.status='Completed' and (o.actual=0 or exists(select 1 from coo_mfg.bom_components x where x.bom=b.id and not exists(select 1 from coo_mfg.consumption c where c."order"=o.id and c.material=x.material)))) then raise exception 'completion_requires_good_output_and_all_materials'; end if;
  update coo_mfg.revision set rev=rev_now+1 where singleton;
  select x into result from jsonb_array_elements(coo_mfg.data()->p_kind) x where x->>'id'=rid;
  insert into coo_mfg.audit(actor,entity,row_id,operation,before_data,after_data)
    values(auth.uid(),p_kind,rid,case when p_is_edit then 'update' else 'insert' end,old,result);
  return public.coo_mfg_snapshot();
end $$;
-- Manufacturing-only grants; no modifications to shared Admin/profile schema.
create function public.coo_mfg_staff_access() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if coo_mfg.actor_role() is distinct from 'admin' then raise exception 'manufacturing_admin_only' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'email',p.email,'can_read',coalesce(a.can_read,false),'can_write',coalesce(a.can_write,false)) order by p.name,p.id)
    from public.profiles p left join coo_mfg.access a on a.user_id=p.id where p.active and p.role='staff'),'[]'::jsonb);
end $$;
create function public.coo_mfg_set_staff_access(p_user_id uuid,p_read boolean,p_write boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if coo_mfg.actor_role() is distinct from 'admin' then raise exception 'manufacturing_admin_only' using errcode='42501'; end if;
  if p_read is null or p_write is null or (p_write and not p_read) then raise exception 'invalid_permissions'; end if;
  perform rev from coo_mfg.revision where singleton for update;
  if coo_mfg.actor_role() is distinct from 'admin' then raise exception 'manufacturing_admin_only' using errcode='42501'; end if;
  if not exists(select 1 from public.profiles p where p.id=p_user_id and p.active and p.role='staff') then raise exception 'invalid_staff_target'; end if;
  select to_jsonb(a) into old from coo_mfg.access a where a.user_id=p_user_id;
  insert into coo_mfg.access values(p_user_id,p_read,p_write) on conflict(user_id) do update set can_read=excluded.can_read,can_write=excluded.can_write;
  insert into coo_mfg.audit(actor,entity,row_id,operation,before_data,after_data)
    values(auth.uid(),'access',p_user_id::text,'access',old,jsonb_build_object('can_read',p_read,'can_write',p_write));
end $$;
-- Explicit, narrow RPC surface. No new user/sign-up or privileged credentials.
revoke all on all functions in schema coo_mfg from public, anon, authenticated, service_role;
revoke all on function public.coo_mfg_snapshot(),public.coo_mfg_save(text,jsonb,bigint,boolean),public.coo_mfg_staff_access(),public.coo_mfg_set_staff_access(uuid,boolean,boolean) from public,anon,authenticated,service_role;
grant execute on function public.coo_mfg_snapshot(),public.coo_mfg_save(text,jsonb,bigint,boolean),public.coo_mfg_staff_access(),public.coo_mfg_set_staff_access(uuid,boolean,boolean) to authenticated;
notify pgrst, 'reload schema';
commit;
