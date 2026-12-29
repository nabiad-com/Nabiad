-- Review-only COO candidate, stacked after coo_bridge_security_candidate.sql.
-- Apply solely to disposable CI until separate owner approval, schema/backup/rollback checks.
-- No actual company mappings, operators, source records, production settings or scheduler activated.
BEGIN;
DO $$
BEGIN
 IF to_regprocedure('coo_bridge_private.company_allowed(text)') IS NULL
 OR to_regprocedure('public.coo_bridge_request_guard()') IS NULL
 OR to_regprocedure('public.my_role()') IS NULL
 OR (SELECT count(*) FROM public.tally_bridge_users)<>0
 THEN RAISE EXCEPTION 'Controlled backfill requires verified bridge security candidate and zero registered operators'; END IF;
END $$;
-- Fail rather than collapse pre-existing case variants. This also protects against
-- races with older writers using the differently-cased identity.
CREATE UNIQUE INDEX coo_backfill_canonical_voucher_identity
 ON public.tally_vouchers(company,lower(btrim(guid)));
CREATE TABLE coo_bridge_private.backfill_operators (
 user_id uuid PRIMARY KEY REFERENCES public.tally_bridge_users(user_id) ON DELETE CASCADE
);
ALTER TABLE coo_bridge_private.backfill_operators ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON coo_bridge_private.backfill_operators FROM PUBLIC,anon,authenticated;

CREATE TABLE public.coo_voucher_type_map (
 company text NOT NULL CHECK(length(company) BETWEEN 1 AND 300 AND company=btrim(company)),
 source_type text NOT NULL CHECK(length(source_type) BETWEEN 1 AND 300 AND source_type=btrim(source_type)),
 kind text NOT NULL CHECK(kind IN ('financial','inventory','order')),
 approved_by uuid NOT NULL REFERENCES auth.users(id),
 approved_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(company,source_type)
);
CREATE TABLE public.coo_backfill_receipts (
 company text NOT NULL,
 guid text NOT NULL CHECK(length(guid) BETWEEN 1 AND 300 AND guid ~ '^[a-z0-9][a-z0-9._:-]*$'),
 vdate date NOT NULL,
 source_type text NOT NULL,
 source_hash text NOT NULL CHECK(source_hash ~ '^[0-9a-f]{64}$'),
 kind text NOT NULL CHECK(kind IN ('financial','inventory','order')),
 financial_written boolean NOT NULL,
 inventory_written boolean NOT NULL,
 written_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(company,guid)
);
CREATE TABLE public.coo_inventory_vouchers (
 company text NOT NULL,
 guid text NOT NULL,
 vdate date NOT NULL,
 source_type text NOT NULL,
 voucher_no text,
 alter_id bigint,
 kind text NOT NULL CHECK(kind IN ('financial','inventory','order')),
 lines jsonb NOT NULL CHECK(jsonb_typeof(lines)='array' AND jsonb_array_length(lines)>0),
 PRIMARY KEY(company,guid),
 FOREIGN KEY(company,guid) REFERENCES public.coo_backfill_receipts(company,guid)
);
CREATE INDEX coo_inventory_vouchers_date_idx ON public.coo_inventory_vouchers(company,vdate);
CREATE TABLE public.coo_backfill_exceptions (
 exception_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 company text NOT NULL,
 guid text NOT NULL,
 vdate date NOT NULL,
 source_type text NOT NULL,
 source_hash text NOT NULL CHECK(source_hash ~ '^[0-9a-f]{64}$'),
 reason text NOT NULL,
 details jsonb NOT NULL DEFAULT '[]'::jsonb,
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','acknowledged')),
 first_seen timestamptz NOT NULL DEFAULT now(),
 acknowledged_at timestamptz,
 acknowledged_by uuid REFERENCES auth.users(id),
 acknowledgement_note text,
 UNIQUE(company,guid,source_hash,reason)
);
CREATE INDEX coo_backfill_exceptions_queue_idx ON public.coo_backfill_exceptions(company,state,vdate);
-- Verified app admin with owned, active AAL2 session; no user metadata claims.
CREATE FUNCTION coo_bridge_private.backfill_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(public.my_role()='admin',false)
 AND coalesce((SELECT auth.jwt()->>'aal'),'')='aal2'
 AND EXISTS (SELECT 1 FROM auth.sessions s JOIN auth.users u ON u.id=s.user_id
             WHERE s.user_id=(SELECT auth.uid()) AND s.id::text=(SELECT auth.jwt()->>'session_id')
             AND s.aal::text='aal2' AND (s.not_after IS NULL OR s.not_after>now())
             AND (u.banned_until IS NULL OR u.banned_until<=now()))
 AND EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id=(SELECT auth.uid()) AND f.status='verified')
$$;
CREATE FUNCTION coo_bridge_private.backfill_operator() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.is_tally_bridge() AND EXISTS(
   SELECT 1 FROM coo_bridge_private.backfill_operators o WHERE o.user_id=(SELECT auth.uid()))
$$;
REVOKE ALL ON FUNCTION coo_bridge_private.backfill_admin(),coo_bridge_private.backfill_operator() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION coo_bridge_private.backfill_admin(),coo_bridge_private.backfill_operator() TO authenticated;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['coo_voucher_type_map','coo_backfill_receipts','coo_inventory_vouchers','coo_backfill_exceptions'] LOOP
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC,anon,authenticated',t);
  EXECUTE format('GRANT SELECT ON public.%I TO authenticated',t);
  EXECUTE format('CREATE POLICY scoped_read ON public.%I FOR SELECT TO authenticated USING (
      (SELECT coo_bridge_private.backfill_admin()) OR
      ((SELECT coo_bridge_private.backfill_operator()) AND coo_bridge_private.company_allowed(company)))',t);
 END LOOP;
END $$;

CREATE FUNCTION coo_bridge_private.builtin_kind(t text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE
 WHEN t IN ('Sales','Purchase','Payment','Receipt','Journal','Contra','Credit Note','Debit Note') THEN 'financial'
 WHEN t IN ('Stock Journal','Physical Stock','Delivery Note','Receipt Note','Rejections In','Rejections Out','Material In','Material Out','Material Transfer') THEN 'inventory'
 WHEN t IN ('Sales Order','Purchase Order') THEN 'order'
 END
$$;
REVOKE ALL ON FUNCTION coo_bridge_private.builtin_kind(text) FROM PUBLIC,anon,authenticated;

-- The only privileged write helpers are private, with explicit active-session
-- and company authorization, fixed SQL, empty search path, no dynamic payload SQL.
CREATE FUNCTION coo_bridge_private.approve_type(p_company text,p_source_type text,p_kind text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE old_kind text;
BEGIN
 IF NOT coo_bridge_private.backfill_admin() THEN RAISE EXCEPTION 'Verified admin required' USING ERRCODE='42501'; END IF;
 IF p_company IS NULL OR p_company<>btrim(p_company) OR length(p_company) NOT BETWEEN 1 AND 300
 OR p_source_type IS NULL OR p_source_type<>btrim(p_source_type) OR length(p_source_type) NOT BETWEEN 1 AND 300
 OR p_kind IS NULL OR p_kind NOT IN ('financial','inventory','order')
 OR coo_bridge_private.builtin_kind(p_source_type) IS NOT NULL
 THEN RAISE EXCEPTION 'Invalid custom mapping' USING ERRCODE='22023'; END IF;
 INSERT INTO public.coo_voucher_type_map(company,source_type,kind,approved_by)
 VALUES(p_company,p_source_type,p_kind,auth.uid()) ON CONFLICT DO NOTHING;
 SELECT kind INTO old_kind FROM public.coo_voucher_type_map WHERE company=p_company AND source_type=p_source_type;
 IF old_kind IS DISTINCT FROM p_kind THEN RAISE EXCEPTION 'Mapping already approved with another kind; review required' USING ERRCODE='22023'; END IF;
 RETURN true;
END $$;
CREATE FUNCTION coo_bridge_private.ack_exception(p_exception_id bigint,p_note text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT coo_bridge_private.backfill_admin() THEN RAISE EXCEPTION 'Verified admin required' USING ERRCODE='42501'; END IF;
 IF p_note IS NULL OR length(btrim(p_note)) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Review note required' USING ERRCODE='22023'; END IF;
 UPDATE public.coo_backfill_exceptions SET state='acknowledged',acknowledged_at=now(),acknowledged_by=auth.uid(),acknowledgement_note=btrim(p_note)
 WHERE exception_id=p_exception_id AND state='pending';
 RETURN FOUND;
END $$;

CREATE FUNCTION coo_bridge_private.apply_backfill(p_company text,p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
 r jsonb; e jsonb; l jsonb; b jsonb; x jsonb; ledger_json jsonb;
 guid_v text; date_v date; type_v text; kind_v text; hash_v text; reason_v text; status_v text;
 cents_v numeric; net_v numeric; debit_v numeric; line_no_v integer; amount_v numeric;
 raw_qty text; qty_parts text[];
 receipt_v public.coo_backfill_receipts%ROWTYPE; old_v public.tally_vouchers%ROWTYPE;
 has_receipt boolean; has_old boolean; quantity_bad boolean; ids text[]:=ARRAY[]::text[];
 result jsonb:='[]'::jsonb; 
BEGIN
 IF NOT coo_bridge_private.backfill_operator() OR NOT coo_bridge_private.company_allowed(p_company) THEN
   RAISE EXCEPTION 'Backfill operator scope denied' USING ERRCODE='42501'; END IF;
 IF p_company IS NULL OR p_company<>btrim(p_company) OR length(p_company) NOT BETWEEN 1 AND 300
 OR p_rows IS NULL OR jsonb_typeof(p_rows)<>'array' THEN RAISE EXCEPTION 'Invalid batch' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_rows) NOT BETWEEN 1 AND 50 OR octet_length(p_rows::text)>6291456 THEN
    RAISE EXCEPTION 'Batch size outside bound' USING ERRCODE='22023'; END IF;
 -- Serialize company-key decisions across concurrent RPC calls. Canonical unique
 -- index remains the final protection even if a legacy writer races.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_company,731));
 FOR r IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
  IF jsonb_typeof(r)<>'object'
    OR NOT (r ?& ARRAY['guid','vdate','vtype','vno','narration','alter_id','cancelled','entries','inventory','issues','counter_company'])
    OR r-ARRAY['guid','vdate','vtype','vno','narration','alter_id','cancelled','entries','inventory','issues','counter_company'] <> '{}'::jsonb
    THEN RAISE EXCEPTION 'Invalid source row shape' USING ERRCODE='22023'; END IF;
  guid_v=r->>'guid';type_v=r->>'vtype';
  IF jsonb_typeof(r->'guid')<>'string' OR length(guid_v) NOT BETWEEN 1 AND 300 OR guid_v !~ '^[a-z0-9][a-z0-9._:-]*$' OR guid_v=ANY(ids)
  OR jsonb_typeof(r->'vtype')<>'string' OR type_v<>btrim(type_v) OR length(type_v) NOT BETWEEN 1 AND 300
  OR jsonb_typeof(r->'vdate')<>'string' OR (r->>'vdate') !~ '^\d{4}-\d{2}-\d{2}$'
  OR jsonb_typeof(r->'cancelled')<>'boolean'
  OR jsonb_typeof(r->'vno') NOT IN ('string','null') OR length(r->>'vno')>300
  OR jsonb_typeof(r->'narration') NOT IN ('string','null') OR length(r->>'narration')>8000
  OR jsonb_typeof(r->'counter_company') NOT IN ('string','null') OR length(r->>'counter_company')>300 OR r->>'counter_company'=p_company
  OR jsonb_typeof(r->'alter_id') NOT IN ('number','null')
  OR (r->>'alter_id' IS NOT NULL AND (r->>'alter_id') !~ '^\d{1,18}$')
  OR jsonb_typeof(r->'entries')<>'array' OR jsonb_typeof(r->'inventory')<>'array' OR jsonb_typeof(r->'issues')<>'array'
  THEN RAISE EXCEPTION 'Invalid or repeated source identity/field' USING ERRCODE='22023'; END IF;
  ids=array_append(ids,guid_v);date_v=(r->>'vdate')::date;
  IF to_char(date_v,'YYYY-MM-DD')<>r->>'vdate' OR jsonb_array_length(r->'entries')>2000 OR jsonb_array_length(r->'inventory')>2000 OR jsonb_array_length(r->'issues')>12
  THEN RAISE EXCEPTION 'Invalid source bounds' USING ERRCODE='22023'; END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(r->'issues') LOOP
   IF jsonb_typeof(x)<>'string' OR x#>>'{}' NOT IN ('invalid_ledger','unsupported_accounting','unsupported_inventory','incomplete_quantity','accounting_without_direct_ledger','unbalanced_ledger','unexplained_allocation','cancelled_source','ambiguous_counter_company')
   THEN RAISE EXCEPTION 'Invalid issue code' USING ERRCODE='22023'; END IF;
  END LOOP;
  ledger_json='[]'::jsonb;net_v=0;debit_v=0;
  FOR e IN SELECT value FROM jsonb_array_elements(r->'entries') LOOP
   IF jsonb_typeof(e)<>'object' OR NOT(e ?& ARRAY['ledger','amount_cents']) OR e-ARRAY['ledger','amount_cents']<>'{}'::jsonb
   OR jsonb_typeof(e->'ledger')<>'string' OR length(btrim(e->>'ledger')) NOT BETWEEN 1 AND 300
   OR jsonb_typeof(e->'amount_cents')<>'number' OR (e->>'amount_cents') !~ '^-?\d{1,17}$'
   THEN RAISE EXCEPTION 'Invalid ledger payload' USING ERRCODE='22023'; END IF;
   cents_v=(e->>'amount_cents')::numeric;net_v=net_v+cents_v;debit_v=debit_v+greatest(0,-cents_v);
   ledger_json=ledger_json||jsonb_build_array(jsonb_build_object('ledger',e->>'ledger','amount',cents_v/100));
  END LOOP;
  quantity_bad=false;line_no_v=0;
  FOR l IN SELECT value FROM jsonb_array_elements(r->'inventory') LOOP
   line_no_v=line_no_v+1;
   IF jsonb_typeof(l)<>'object' OR NOT(l ?& ARRAY['line_no','stock_item','actual_qty','billed_qty','quantity','unit','direction','godown','rate','amount_raw','batches'])
   OR l-ARRAY['line_no','stock_item','actual_qty','billed_qty','quantity','unit','direction','godown','rate','amount_raw','batches']<>'{}'::jsonb
   OR jsonb_typeof(l->'line_no')<>'number' OR l->>'line_no'<>line_no_v::text
   OR jsonb_typeof(l->'quantity') NOT IN ('string','null') OR jsonb_typeof(l->'batches')<>'array'
   OR l->>'direction' NOT IN ('in','out','unspecified')
   THEN RAISE EXCEPTION 'Invalid inventory line shape' USING ERRCODE='22023'; END IF;
   FOR x IN SELECT value FROM jsonb_each(l-ARRAY['line_no','quantity','batches']) LOOP
    IF jsonb_typeof(x)<>'string' OR length(x#>>'{}')>300 THEN RAISE EXCEPTION 'Invalid inventory scalar' USING ERRCODE='22023'; END IF;
   END LOOP;
   IF length(btrim(l->>'stock_item'))=0 OR l->>'quantity' IS NULL
   OR (l->>'quantity') !~ '^[+-]?[0-9]{1,15}(\.[0-9]{1,12})?$'
   THEN quantity_bad=true;
   ELSIF (l->>'quantity')::numeric=0 THEN quantity_bad=true; END IF;
   raw_qty=coalesce(nullif(l->>'actual_qty',''),nullif(l->>'billed_qty',''));
   IF raw_qty IS NULL THEN quantity_bad=true;
   ELSE
    qty_parts=regexp_match(btrim(raw_qty),'^([+-]?(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?|[+-]?\.[0-9]+)[[:space:]]*([^0-9[:cntrl:]]*)$');
    IF qty_parts IS NULL OR l->>'quantity' IS NULL OR l->>'unit' IS DISTINCT FROM btrim(qty_parts[2])
    THEN quantity_bad=true;
    ELSIF (l->>'quantity') ~ '^[+-]?[0-9]{1,15}(\.[0-9]{1,12})?$' THEN
     IF replace(qty_parts[1],',','')::numeric<>(l->>'quantity')::numeric THEN quantity_bad=true; END IF;
    END IF;
   END IF;
   IF jsonb_array_length(l->'batches')>2000 THEN RAISE EXCEPTION 'Batch allocation bound exceeded' USING ERRCODE='22023'; END IF;
   FOR b IN SELECT value FROM jsonb_array_elements(l->'batches') LOOP
    IF jsonb_typeof(b)<>'object' OR NOT(b ?& ARRAY['godownname','destinationgodownname','batchname','actualqty','billedqty','amount'])
    OR b-ARRAY['godownname','destinationgodownname','batchname','actualqty','billedqty','amount']<>'{}'::jsonb
    THEN RAISE EXCEPTION 'Invalid batch allocation shape' USING ERRCODE='22023'; END IF;
    FOR x IN SELECT value FROM jsonb_each(b) LOOP
     IF jsonb_typeof(x)<>'string' OR length(x#>>'{}')>300 THEN RAISE EXCEPTION 'Invalid batch scalar' USING ERRCODE='22023'; END IF;
    END LOOP;
   END LOOP;
  END LOOP;
  hash_v=encode(sha256(convert_to(r::text,'UTF8')),'hex');
  kind_v=coo_bridge_private.builtin_kind(type_v);
  IF kind_v IS NULL THEN SELECT kind INTO kind_v FROM public.coo_voucher_type_map WHERE company=p_company AND source_type=type_v; END IF;
  SELECT * INTO receipt_v FROM public.coo_backfill_receipts WHERE company=p_company AND guid=guid_v;
  has_receipt=FOUND;
  SELECT * INTO old_v FROM public.tally_vouchers WHERE company=p_company AND lower(btrim(guid))=guid_v;
  has_old=FOUND;
  reason_v=NULL;status_v=NULL;
  IF has_receipt THEN
   IF receipt_v.source_hash=hash_v AND receipt_v.kind=kind_v THEN status_v='replayed';
   ELSE reason_v='accepted_identity_conflict'; END IF;
  ELSIF has_old THEN
   IF NOT old_v.deleted AND old_v.vdate=date_v AND old_v.vtype=type_v AND old_v.vno IS NOT DISTINCT FROM r->>'vno'
   AND old_v.narration IS NOT DISTINCT FROM r->>'narration' AND old_v.alter_id IS NOT DISTINCT FROM (r->>'alter_id')::bigint
   AND old_v.cancelled=(r->>'cancelled')::boolean AND old_v.amount=debit_v/100 AND old_v.entries=ledger_json
   AND old_v.counter_company IS NOT DISTINCT FROM r->>'counter_company'
   AND jsonb_array_length(r->'inventory')=0 AND jsonb_array_length(r->'issues')=0
   THEN status_v='existing_unchanged'; ELSE reason_v='historical_conflict'; END IF;
  ELSIF quantity_bad THEN reason_v='incomplete_quantity';
  ELSIF jsonb_array_length(r->'issues')>0 THEN reason_v='source_validation';
  ELSIF (r->>'cancelled')::boolean THEN reason_v='cancelled_source';
  ELSIF kind_v IS NULL THEN reason_v='unmapped_type';
  ELSIF kind_v='financial' AND (jsonb_array_length(ledger_json)<2 OR net_v<>0 OR debit_v<=0 OR debit_v>99999999999999999)
    THEN reason_v='invalid_financial';
  ELSIF kind_v IN ('inventory','order') AND (jsonb_array_length(ledger_json)<>0 OR jsonb_array_length(r->'inventory')=0 OR r->>'counter_company' IS NOT NULL)
    THEN reason_v='invalid_inventory';
  END IF;
  IF status_v IS NULL AND reason_v IS NULL THEN
   IF kind_v='financial' THEN
    -- No UPDATE or soft-delete path, even on concurrent collision.
    INSERT INTO public.tally_vouchers(company,guid,vdate,vtype,vno,narration,amount,entries,counter_company,alter_id,cancelled,deleted)
    VALUES(p_company,guid_v,date_v,type_v,r->>'vno',r->>'narration',debit_v/100,ledger_json,r->>'counter_company',(r->>'alter_id')::bigint,false,false)
    ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN reason_v='identity_race'; END IF;
   ELSE
    -- Protect inventory-only identity against a concurrent legacy financial write.
    -- Backfill operators cannot use the legacy table endpoint; other legacy
    -- writers are not permitted during the approved initial load.
    IF EXISTS(SELECT 1 FROM public.tally_vouchers WHERE company=p_company AND lower(btrim(guid))=guid_v) THEN reason_v='identity_race'; END IF;
   END IF;
   IF reason_v IS NULL THEN
    INSERT INTO public.coo_backfill_receipts(company,guid,vdate,source_type,source_hash,kind,financial_written,inventory_written)
    VALUES(p_company,guid_v,date_v,type_v,hash_v,kind_v,kind_v='financial',jsonb_array_length(r->'inventory')>0);
    IF jsonb_array_length(r->'inventory')>0 THEN
     INSERT INTO public.coo_inventory_vouchers(company,guid,vdate,source_type,voucher_no,alter_id,kind,lines)
     VALUES(p_company,guid_v,date_v,type_v,r->>'vno',(r->>'alter_id')::bigint,kind_v,r->'inventory');
    END IF;
    status_v='inserted_'||kind_v;
   END IF;
  END IF;
  IF reason_v IS NOT NULL THEN
   INSERT INTO public.coo_backfill_exceptions(company,guid,vdate,source_type,source_hash,reason,details)
   VALUES(p_company,guid_v,date_v,type_v,hash_v,reason_v,r->'issues') ON CONFLICT DO NOTHING;
   status_v='held';
  END IF;
  result=result||jsonb_build_array(jsonb_build_object('guid',guid_v,'status',status_v,'reason',reason_v));
 END LOOP;
 RETURN result;
END $$;

-- A legacy writer cannot create a competing mirror row for an accepted
-- inventory/order identity, or modify an accepted financial row.
CREATE FUNCTION coo_bridge_private.protect_backfill_identity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF TG_OP='UPDATE' AND (OLD.company,lower(btrim(OLD.guid))) IS DISTINCT FROM (NEW.company,lower(btrim(NEW.guid))) THEN
   -- A cross-key move is not part of controlled backfill. Do not lock two
   -- unrelated companies in arbitrary order; fail only if a protected key is involved.
   IF EXISTS(SELECT 1 FROM public.coo_backfill_receipts r WHERE (r.company,r.guid) IN ((OLD.company,lower(btrim(OLD.guid))),(NEW.company,lower(btrim(NEW.guid)))))
   THEN RAISE EXCEPTION 'Controlled backfill identity is immutable' USING ERRCODE='42501'; END IF;
   -- Prevent a cross-key update racing the initial load: legacy moves require separate review.
   RAISE EXCEPTION 'Mirror identity moves require review' USING ERRCODE='42501';
 END IF;
 IF TG_OP IN ('UPDATE','DELETE') THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(OLD.company,731));
  IF EXISTS(SELECT 1 FROM public.coo_backfill_receipts r WHERE r.company=OLD.company AND r.guid=lower(btrim(OLD.guid)))
  THEN RAISE EXCEPTION 'Controlled backfill identity is immutable' USING ERRCODE='42501'; END IF;
 END IF;
 IF TG_OP='INSERT' THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.company,731));
  IF EXISTS(SELECT 1 FROM public.coo_backfill_receipts r WHERE r.company=NEW.company AND r.guid=lower(btrim(NEW.guid)))
  THEN RAISE EXCEPTION 'Controlled backfill identity is immutable' USING ERRCODE='42501'; END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$;
REVOKE ALL ON FUNCTION coo_bridge_private.protect_backfill_identity() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER coo_backfill_identity_guard BEFORE INSERT OR UPDATE OR DELETE ON public.tally_vouchers
 FOR EACH ROW EXECUTE FUNCTION coo_bridge_private.protect_backfill_identity();

-- No direct write privileges; these public RPC wrappers are SECURITY INVOKER.
REVOKE ALL ON FUNCTION coo_bridge_private.approve_type(text,text,text),coo_bridge_private.ack_exception(bigint,text),coo_bridge_private.apply_backfill(text,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION coo_bridge_private.approve_type(text,text,text),coo_bridge_private.ack_exception(bigint,text),coo_bridge_private.apply_backfill(text,jsonb) TO authenticated;
CREATE FUNCTION public.coo_backfill_apply(p_company text,p_rows jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT coo_bridge_private.apply_backfill(p_company,p_rows) $$;
CREATE FUNCTION public.coo_backfill_approve_type(p_company text,p_source_type text,p_kind text) RETURNS boolean
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT coo_bridge_private.approve_type(p_company,p_source_type,p_kind) $$;
CREATE FUNCTION public.coo_backfill_ack_exception(p_exception_id bigint,p_note text) RETURNS boolean
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT coo_bridge_private.ack_exception(p_exception_id,p_note) $$;
REVOKE ALL ON FUNCTION public.coo_backfill_apply(text,jsonb),public.coo_backfill_approve_type(text,text,text),public.coo_backfill_ack_exception(bigint,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.coo_backfill_apply(text,jsonb),public.coo_backfill_approve_type(text,text,text),public.coo_backfill_ack_exception(bigint,text) TO authenticated;

-- Backfill operators have no legacy direct mirror write route. Preserve old
-- policy for legacy bridge identities, but require a separate operator role.
CREATE OR REPLACE FUNCTION public.coo_bridge_request_guard() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE p text:=btrim(coalesce(current_setting('request.path',true),''),'/');
 m text:=coalesce(current_setting('request.method',true),'');
BEGIN
 IF EXISTS(SELECT 1 FROM public.tally_bridge_users b WHERE b.user_id=(SELECT auth.uid())) THEN
  IF NOT public.is_tally_bridge() THEN RAISE EXCEPTION 'COO bridge request denied' USING ERRCODE='42501'; END IF;
  IF coo_bridge_private.backfill_operator() THEN
   IF NOT ((p IN ('tally_vouchers','coo_voucher_type_map','coo_backfill_receipts','coo_inventory_vouchers','coo_backfill_exceptions') AND m IN ('GET','HEAD'))
         OR (p='rpc/coo_backfill_apply' AND m='POST'))
   THEN RAISE EXCEPTION 'COO controlled backfill request denied' USING ERRCODE='42501'; END IF;
  ELSIF p NOT IN ('tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock') OR m NOT IN ('GET','HEAD','POST','PATCH') THEN
   RAISE EXCEPTION 'COO legacy bridge request denied' USING ERRCODE='42501';
  END IF;
 ELSE
   PERFORM public.api_request_guard();
 END IF;
END $$;

-- Direct SQL/PostgREST legacy mutations by an operator are independently denied
-- by a restrictive policy, even if the request pre-hook changes.
CREATE POLICY coo_backfill_no_direct_insert ON public.tally_vouchers AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (NOT (SELECT coo_bridge_private.backfill_operator()));
CREATE POLICY coo_backfill_no_direct_update ON public.tally_vouchers AS RESTRICTIVE FOR UPDATE TO authenticated USING (NOT (SELECT coo_bridge_private.backfill_operator())) WITH CHECK (NOT (SELECT coo_bridge_private.backfill_operator()));
CREATE POLICY coo_backfill_no_direct_delete ON public.tally_vouchers AS RESTRICTIVE FOR DELETE TO authenticated USING (NOT (SELECT coo_bridge_private.backfill_operator()));
COMMIT;
NOTIFY pgrst,'reload schema';
NOTIFY pgrst,'reload config';
