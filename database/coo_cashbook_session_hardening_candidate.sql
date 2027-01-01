-- COO-only candidate. NOT part of historical migration replay/production release.
-- Do not apply without separate approval, operator-confirmed project identity
-- and catalog backup. No row updates or privilege changes during migration.
BEGIN;
DO $preflight$
DECLARE r record; p record;
BEGIN
  IF to_regnamespace('coo_bridge_private') IS NULL
     OR to_regprocedure('public.coo_bridge_request_guard()') IS NULL
     OR to_regprocedure('public.my_role()') IS NULL
     OR md5(pg_get_functiondef(to_regprocedure('public.my_role()'))) IS DISTINCT FROM '987d1c53959f93f1495f46f00931155e'
  THEN RAISE EXCEPTION 'COO role/bridge baseline mismatch; stop'; END IF;
  FOR r IN SELECT * FROM (VALUES
    ('public.cashbook_write(date,timestamptz,text,text,integer,jsonb)', '294faf12b57894ef1a52c3eeb4926e8a', '5aebdfdcfc2a82e43734df1198684e99'),
    ('public.cashbook_edit_imported(date,text,text,timestamptz,jsonb)', 'ab8a07a3b702bf565ed24f89466152bd', '4a9cf24093783fdfbccc285bb04f1c23')
  ) AS expected(signature, baseline_hash, candidate_hash)
  LOOP
    SELECT prosrc, prosecdef, proconfig, proowner, oid INTO p
      FROM pg_proc WHERE oid=to_regprocedure(r.signature);
    IF NOT FOUND OR NOT p.prosecdef OR p.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
       OR pg_get_userbyid(p.proowner) <> 'postgres'
       OR md5(replace(p.prosrc,chr(13)||chr(10),chr(10))) NOT IN (r.baseline_hash,r.candidate_hash)
       OR has_function_privilege('anon',p.oid,'EXECUTE')
       OR NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
    THEN RAISE EXCEPTION 'Cashbook catalog compatibility mismatch; stop: %', r.signature;
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname='public' AND c.relname IN ('cashbook_days','cash_tally_vouchers') AND c.relrowsecurity) <> 2
     OR has_table_privilege('authenticated','public.cashbook_days','INSERT,UPDATE,DELETE')
     OR has_table_privilege('anon','public.cashbook_days','INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated','public.cash_tally_vouchers','INSERT,UPDATE,DELETE')
     OR has_table_privilege('anon','public.cash_tally_vouchers','INSERT,UPDATE,DELETE')
  THEN RAISE EXCEPTION 'Cashbook RLS or direct-write baseline mismatch; stop'; END IF;
END;
$preflight$;

create or replace function public.cashbook_write(
  p_date date, p_version timestamptz, p_action text,
  p_side text default null, p_index integer default null,
  p_data jsonb default '{}'::jsonb
) returns public.cashbook_days
language plpgsql security definer set search_path = '' as $$
declare
  verified_role text;
  actor public.profiles;
  book public.cashbook_days;
  entries jsonb;
  prior jsonb;
  item jsonb;
  opened numeric;
  reference jsonb;
  fresh boolean;
  local_day date := (now() at time zone 'Asia/Dhaka')::date;
  in_day_window boolean;
  may_enter boolean;
  may_edit boolean;
begin
  verified_role := public.my_role();
  if verified_role is null or verified_role not in ('admin','staff') then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id = auth.uid() and active;
  if not found or actor.role is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  if p_date is null or p_date > local_day then raise exception 'cashbook_date'; end if;
  perform pg_advisory_xact_lock(hashtext('nabiad.cashbook'), p_date - date '2000-01-01');
  select * into book from public.cashbook_days where date = p_date for update;
  fresh := not found;
  -- Refresh role and profile after potentially waiting on the day lock.
  if public.my_role() is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id = auth.uid() and active;
  if not found or actor.role is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  in_day_window := p_date >= local_day - actor.edit_days;
  may_enter := actor.role = 'admin' or coalesce(public.module_access_flag('cash','entry'), verified_role = 'staff');
  may_edit := actor.role = 'admin' or coalesce(public.module_access_flag('cash','edit'), verified_role = 'staff');
  if (fresh and p_version is not null) or (not fresh and book.updated_at is distinct from p_version) then
    raise exception 'cashbook_conflict' using errcode = '40001';
  end if;
  if fresh then
    if p_action not in ('add','balance','close') or not may_enter or (actor.role = 'staff' and not in_day_window) then
      raise exception 'cashbook_permission' using errcode = '42501';
    end if;
    select q.cash into opened from (
      select b.date, coalesce(b.cash_in_hand, b.opening_cash + b.total_receipt - b.total_payment) as cash, 1 as priority
        from public.cashbook_days b where b.date < p_date and b.status = 'final'
      union all
      select c.date, coalesce(c.cash_in_hand, 0), 0
        from public.cash_records c where c.date < p_date and c.status = 'final'
    ) q order by q.date desc, q.priority desc limit 1;
    book.date := p_date;
    book.opening_cash := coalesce(opened, 0);
    book.lines := '{"r":[],"p":[]}'::jsonb;
    book.status := 'draft';
    book.user_id := actor.id;
  end if;

  if p_action in ('add','edit','delete','cancel','restore') then
    if p_side is null or p_side not in ('r','p') then raise exception 'cashbook_side'; end if;
    entries := coalesce(book.lines->p_side, '[]'::jsonb);
    if p_action <> 'add' then
      if p_index is null or p_index < 0 or p_index >= jsonb_array_length(entries) then
        raise exception 'cashbook_conflict' using errcode = '40001';
      end if;
      prior := entries->p_index;
    end if;
    if p_action = 'add' and (not may_enter or (actor.role = 'staff' and not in_day_window)) then
      raise exception 'cashbook_permission' using errcode = '42501';
    elsif p_action in ('edit','cancel','restore') and (not may_edit or (actor.role = 'staff'
      and not public.can_edit_cheque((prior->>'uid')::uuid, (prior->>'created_at')::timestamptz))) then
      raise exception 'cashbook_permission' using errcode = '42501';
    elsif p_action = 'delete' and actor.role <> 'admin' then
      raise exception 'cashbook_permission' using errcode = '42501';
    end if;

    if p_action = 'delete' then
      entries := entries - p_index;
    elsif p_action = 'cancel' then
      -- soft-cancel: keep the line for audit, leave it out of every total
      if coalesce((prior->>'x')::boolean, false) then raise exception 'cashbook_conflict' using errcode = '40001'; end if;
      entries := jsonb_set(entries, array[p_index::text],
        prior || jsonb_build_object('x', true, 'xby', actor.name, 'xat', statement_timestamp()::text));
    elsif p_action = 'restore' then
      if not coalesce((prior->>'x')::boolean, false) then raise exception 'cashbook_conflict' using errcode = '40001'; end if;
      entries := jsonb_set(entries, array[p_index::text], prior - 'x' - 'xby' - 'xat');
    else
      if p_action = 'edit' and coalesce((prior->>'x')::boolean, false) then raise exception 'cashbook_cancelled'; end if;
      if coalesce(trim(p_data->>'n'), '') = '' or jsonb_typeof(p_data->'a') is distinct from 'number'
         or (p_data->>'a')::numeric = 0 or (p_data->>'a')::numeric <> round((p_data->>'a')::numeric, 2) then
        raise exception 'cashbook_invalid_line';
      end if;
      if coalesce(p_data->>'k','') <> '' and not (
        (p_side = 'r' and p_data->>'k' in ('cz_cos','cz_food','cz_oth','cz_chem','niramoy','dist','suspense','bank_in'))
        or (p_side = 'p' and p_data->>'k' in ('bank_out','lc','loans','supp','p_oth'))
      ) then raise exception 'cashbook_invalid_group'; end if;
      if p_data->>'k' in ('bank_in','bank_out') and not exists (
        select 1 from public.accounts where code = p_data->>'c'
      ) then raise exception 'cashbook_bank_required'; end if;
      item := jsonb_strip_nulls(jsonb_build_object(
        'n', trim(p_data->>'n'), 'a', (p_data->>'a')::numeric,
        'k', nullif(p_data->>'k',''), 'c', case when p_data->>'k' in ('bank_in','bank_out') then p_data->>'c' end,
        'ref', nullif(p_data->>'ref',''), 'note', nullif(p_data->>'note',''),
        'uid', case when p_action = 'add' then actor.id::text else prior->>'uid' end,
        'created_at', case when p_action = 'add' then statement_timestamp()::text else prior->>'created_at' end
      ));
      entries := case when p_action = 'add' then entries || jsonb_build_array(item)
        else jsonb_set(entries, array[p_index::text], item) end;
    end if;
    book.lines := jsonb_set(book.lines, array[p_side], entries);
  elsif p_action in ('balance','close') then
    if actor.role = 'staff' and (not in_day_window or book.user_id is distinct from actor.id
      or (case when book.status = 'final' then not may_edit else not (may_enter or may_edit) end)) then
      raise exception 'cashbook_permission' using errcode = '42501';
    end if;
    if p_data ? 'cash_in_hand' then
      if jsonb_typeof(p_data->'cash_in_hand') not in ('null','number')
        or (book.status = 'final' and p_data->'cash_in_hand' = 'null'::jsonb) then
        raise exception 'cashbook_count_required';
      end if;
      book.cash_in_hand := (p_data->>'cash_in_hand')::numeric;
    end if;
    if p_data ? 'remarks' then book.remarks := nullif(trim(p_data->>'remarks'), ''); end if;
    if p_data ? 'opening_cash' and actor.role = 'admin' then
      book.opening_cash := (p_data->>'opening_cash')::numeric;
    end if;
    if p_action = 'close' then
      if book.cash_in_hand is null then raise exception 'cashbook_count_required'; end if;
      if book.status <> 'final' then
        if exists (
          select 1 from jsonb_array_elements(coalesce(book.lines->'r','[]'::jsonb) || coalesce(book.lines->'p','[]'::jsonb)) l
          where coalesce((l->>'x')::boolean, false) = false and l->>'k' in ('bank_in','bank_out') and not exists (select 1 from public.accounts a where a.code = l->>'c')
        ) then raise exception 'cashbook_bank_required'; end if;
        select jsonb_build_object(
          'at', statement_timestamp(),
          'bank', (select sum(b.total) from public.balances b join public.accounts a on a.code = b.code where a.daily and b.date = p_date),
          'collection', coalesce(sum(c.amount), 0),
          'cash', coalesce(sum(c.amount) filter (where lower(trim(c.account)) = 'cash'), 0)
        ) into reference from public.dist_collections c where c.date = p_date and c.status = 'approved';
        book.lines := jsonb_set(book.lines, '{register}', reference);
        book.status := 'final';
      end if;
    end if;
  else
    raise exception 'cashbook_action';
  end if;

  select coalesce(sum((l->>'a')::numeric),0) into book.total_receipt from jsonb_array_elements(coalesce(book.lines->'r','[]'::jsonb)) l where coalesce((l->>'x')::boolean, false) = false;
  select coalesce(sum((l->>'a')::numeric),0) into book.total_payment from jsonb_array_elements(coalesce(book.lines->'p','[]'::jsonb)) l where coalesce((l->>'x')::boolean, false) = false;
  if public.my_role() is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  book.entered_by := actor.name;
  book.updated_at := clock_timestamp();
  insert into public.cashbook_days select (book).*
    on conflict (date) do update set opening_cash = excluded.opening_cash, lines = excluded.lines,
      total_receipt = excluded.total_receipt, total_payment = excluded.total_payment,
      cash_in_hand = excluded.cash_in_hand, remarks = excluded.remarks, status = excluded.status,
      entered_by = excluded.entered_by, updated_at = excluded.updated_at
    returning * into book;
  return book;
end;
$$;

create or replace function public.cashbook_edit_imported(
  p_date date, p_type text, p_ref text, p_version timestamptz, p_data jsonb
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verified_role text;
  actor public.profiles;
  voucher public.cash_tally_vouchers;
  particulars text := btrim(p_data->>'n');
  voucher_ref text := btrim(coalesce(p_data->>'ref', ''));
  narration text := btrim(coalesce(p_data->>'note', ''));
  amount numeric;
  revised jsonb;
begin
  verified_role := public.my_role();
  if verified_role is distinct from 'admin' then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  select * into actor from public.profiles where id = auth.uid() and active;
  if not found or actor.role is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  if p_date is null or p_date > (now() at time zone 'Asia/Dhaka')::date then
    raise exception 'cashbook_date';
  end if;
  if coalesce(length(particulars), 0) not between 1 and 300
    or length(voucher_ref) > 160 or length(narration) > 2000
    or jsonb_typeof(p_data->'a') is distinct from 'number' then
    raise exception 'cashbook_invalid_line';
  end if;
  amount := (p_data->>'a')::numeric;
  if amount <= 0 or amount >= 100000000000000 or amount <> round(amount, 2) then
    raise exception 'cashbook_invalid_line';
  end if;

  select * into voucher from public.cash_tally_vouchers
    where date = p_date and type = p_type and ref = p_ref for update;
  if not found or (voucher.cashbook_edit->>'updated_at')::timestamptz is distinct from p_version then
    raise exception 'cashbook_conflict' using errcode = '40001';
  end if;

  if public.my_role() is distinct from verified_role then
    raise exception 'cashbook_permission' using errcode = '42501';
  end if;
  revised := jsonb_build_object('n', particulars, 'a', amount, 'ref', voucher_ref, 'note', narration,
    'updated_at', clock_timestamp());
  update public.cash_tally_vouchers set cashbook_edit = revised
    where date = p_date and type = p_type and ref = p_ref;

  insert into public.audit_log(user_name, tbl, action, row_key, old, new)
    values (actor.name, 'cash_tally_vouchers', 'update', concat_ws(' · ', p_date, p_type, p_ref),
      coalesce(voucher.cashbook_edit,
        jsonb_build_object('n', coalesce(voucher.report_ledger, voucher.ledger), 'a', voucher.amount, 'ref', voucher.ref)),
      revised);
  return revised;
end;
$$;

-- CREATE OR REPLACE preserves existing signatures, ownership and ACL.
NOTIFY pgrst,'reload schema';
COMMIT;
