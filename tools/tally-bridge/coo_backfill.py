"""Controlled, insert-only initial backfill from an explicitly approved local XML export.
Default is offline planning. Apply is additionally guarded by the existing COO live lock.
No Tally requests, posting, update or delete operations exist in this module.
"""
import argparse
import collections
import datetime as dt
import decimal
import json
import os
from pathlib import Path
import re
import stat
import sys
from xml.etree import ElementTree as ET

import bridge
from coo_boundary import ActivationBlocked, require_activation, require_coo_url

FINANCIAL = ("Sales", "Purchase", "Payment", "Receipt", "Journal", "Contra", "Credit Note", "Debit Note")
INVENTORY = ("Stock Journal", "Physical Stock", "Delivery Note", "Receipt Note", "Rejections In", "Rejections Out", "Material In", "Material Out", "Material Transfer")
ORDER = ("Sales Order", "Purchase Order")
BUILTINS = {name: kind for kind, names in (("financial", FINANCIAL), ("inventory", INVENTORY), ("order", ORDER)) for name in names}
MAX_XML = 64 * 1024 * 1024
MAX_BATCH = 50
MAX_BATCH_BYTES = 4 * 1024 * 1024

class BackfillError(ValueError):
    pass

def tag(el):
    return bridge.local(el.tag)

def scalar(el, name):
    found = [x for x in el if tag(x) == name]
    if len(found)>1 or (found and len(found[0])):
        raise BackfillError("ambiguous scalar")
    return (found[0].text or "").strip() if found else ""

def text_field(el, name, bound=1024):
    v = scalar(el, name)
    if len(v)>bound:
        raise BackfillError("oversized field")
    return v

def value(raw):
    # Strict base-currency figure after the final '='; no silent zero coercion.
    t=raw.split("=")[-1].strip()
    m=re.fullmatch(r"([+-]?)\s*(?:(?:Tk|BDT|Rs|USD|EUR|GBP|[$€£৳])\s*)?([+-]?)\s*((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\.\d+)\s*(?:Tk|BDT|Rs|USD|EUR|GBP|[$€£৳])?",t,re.I)
    if not m or (m[1] and m[2]):
        raise BackfillError("invalid accounting amount")
    n=decimal.Decimal(m[3].replace(",",""))
    if m[1]=="-" or m[2]=="-": n=-n
    if abs(n)>decimal.Decimal("999999999999999.99"):
        raise BackfillError("amount outside bound")
    return n

def cents(n):
    return int((n*100).quantize(decimal.Decimal("1"),rounding=decimal.ROUND_HALF_UP))

def quantity(raw):
    # Keep the exact raw quantity/unit as separate fields. Unknown syntax is held.
    m=re.fullmatch(r"([+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|[+-]?\.\d+)\s*([^\d\x00-\x1f]*?)",raw.strip())
    if not m: return None
    n=decimal.Decimal(m[1].replace(",",""))
    if not n or abs(n)>decimal.Decimal("999999999999999") or len(m[2])>80: return None
    return (format(n,"f"),m[2].strip())

def inventory_line(node, ordinal):
    name=text_field(node,"STOCKITEMNAME",300)
    actual=text_field(node,"ACTUALQTY",200)
    billed=text_field(node,"BILLEDQTY",200)
    # Explicit actual quantity wins; zero actual must not silently use billed.
    raw=actual if actual else billed
    qty=quantity(raw) if raw else None
    t=tag(node)
    direction="in" if t.startswith(("INVENTORYENTRIESIN","ALLINVENTORYENTRIESIN")) else ("out" if t.startswith(("INVENTORYENTRIESOUT","ALLINVENTORYENTRIESOUT")) else "unspecified")
    batches=[]
    for b in node:
        if tag(b).startswith("BATCHALLOCATIONS"):
            batches.append({k.lower():text_field(b,k,300) for k in (
                "GODOWNNAME","DESTINATIONGODOWNNAME","BATCHNAME","ACTUALQTY","BILLEDQTY","AMOUNT")})
    return {"line_no":ordinal,"stock_item":name,"actual_qty":actual,"billed_qty":billed,
            "quantity":qty[0] if qty else None,"unit":qty[1] if qty else "",
            "direction":direction,"godown":text_field(node,"GODOWNNAME",300),
            "rate":text_field(node,"RATE",200),"amount_raw":text_field(node,"AMOUNT",200),"batches":batches}

def voucher_payload(v, day, guid):
    vtype=text_field(v,"VOUCHERTYPENAME",300) or v.get("VCHTYPE","").strip()
    if not vtype or len(vtype)>300: raise BackfillError("invalid voucher type")
    revision=scalar(v,"ALTERID")
    if revision and (not re.fullmatch(r"\d{1,18}",revision) or int(revision)>9223372036854775807):
        raise BackfillError("invalid revision")
    cancelled=scalar(v,"ISCANCELLED").lower()
    if cancelled not in ("","yes","no"):
        raise BackfillError("unknown cancellation state")
    issues=set()
    direct=[]; extra=collections.defaultdict(decimal.Decimal)
    recognized=set()
    lines=[]
    for ch in v:
        t=tag(ch)
        if t.startswith(("ALLLEDGERENTRIES","LEDGERENTRIES")):
            name=text_field(ch,"LEDGERNAME",300)
            raw=scalar(ch,"AMOUNT")
            if name or raw:
                try:
                    if not name: raise BackfillError("missing ledger")
                    direct.append((name,value(raw)))
                    recognized.add(id(ch))
                except BackfillError: issues.add("invalid_ledger")
        elif t.startswith(("ALLINVENTORYENTRIES","INVENTORYENTRIES")):
            if scalar(ch,"STOCKITEMNAME") or scalar(ch,"ACTUALQTY") or scalar(ch,"BILLEDQTY"):
                lines.append(inventory_line(ch,len(lines)+1))
            for a in ch:
                if tag(a).startswith("ACCOUNTINGALLOCATIONS"):
                    name=text_field(a,"LEDGERNAME",300);raw=scalar(a,"AMOUNT")
                    if name or raw:
                        try:
                            if not name: raise BackfillError("missing allocation ledger")
                            extra[name]+=value(raw)
                            recognized.add(id(a))
                        except BackfillError: issues.add("invalid_ledger")
    # Nested accounting or inventory nodes the parser isn't designed to handle must be held.
    for n in v.iter():
        t=tag(n)
        if t.startswith(("ALLLEDGERENTRIES","LEDGERENTRIES","ACCOUNTINGALLOCATIONS")):
            if (scalar(n,"LEDGERNAME") or scalar(n,"AMOUNT")) and id(n) not in recognized:
                issues.add("unsupported_accounting")
    named=sum(1 for n in v.iter() if tag(n)=="STOCKITEMNAME" and (n.text or "").strip())
    if named!=sum(bool(x["stock_item"]) for x in lines):
        issues.add("unsupported_inventory")
    if any(not x["stock_item"] or not x["quantity"] for x in lines):
        issues.add("incomplete_quantity")
    if len(lines)>2000 or len(direct)>2000 or len(extra)>2000:
        raise BackfillError("voucher too large")
    # Preserve direct accounting, add inventory allocations only when they
    # close the direct accounting imbalance. Never discard unexplained allocations.
    ledger=list(direct)
    base=sum((a for _,a in ledger),decimal.Decimal(0))
    additions=[(n,a) for n,a in extra.items() if cents(a)]
    if additions:
        if not direct:
            issues.add("accounting_without_direct_ledger")
        elif abs(base)>=decimal.Decimal("0.005"):
            combined=base+sum((a for _,a in additions),decimal.Decimal(0))
            if abs(combined)<decimal.Decimal("0.005"):
                ledger+=additions
            else: issues.add("unbalanced_ledger")
        else:
            # An already-balanced direct ledger may duplicate item allocation.
            # Only allow a matching name/amount aggregate; otherwise hold.
            totals=collections.defaultdict(decimal.Decimal)
            for n,a in direct: totals[n]+=a
            if any(cents(totals[n])!=cents(a) for n,a in additions):
                issues.add("unexplained_allocation")
    entries=[{"ledger":name,"amount_cents":cents(amount)} for name,amount in ledger]
    if entries and sum(e["amount_cents"] for e in entries)!=0:
        issues.add("unbalanced_ledger")
    if cancelled=="yes": issues.add("cancelled_source")
    return {"guid":guid,"vdate":day,"vtype":vtype,"vno":text_field(v,"VOUCHERNUMBER",300) or None,
            "narration":text_field(v,"NARRATION",8000) or None,"alter_id":int(revision) if revision else None,
            "cancelled":cancelled=="yes","entries":entries,"inventory":lines,"issues":sorted(issues)}

def parse_export(xml, company, start, end, expected_count, intercompany=None):
    if not company or company!=company.strip() or len(company)>300:
        raise BackfillError("invalid company")
    if not 0<expected_count<=100000 or start>end:
        raise BackfillError("invalid expected coverage")
    if len(xml.encode("utf-8"))>MAX_XML: raise BackfillError("oversized source")
    if re.search(r"<!\s*(?:DOCTYPE|ENTITY)\b",xml,re.I): raise BackfillError("DTD/entity refused")
    root=ET.fromstring(bridge.clean_xml(xml))
    if tag(root)!="ENVELOPE": raise BackfillError("unexpected root")
    for n in root.iter():
        if tag(n)=="LINEERROR" or (tag(n)=="STATUS" and (n.text or "").strip()=="0"):
            raise BackfillError("error export")
        if tag(n)=="SVCURRENTCOMPANY" and (n.text or "").strip()!=company:
            raise BackfillError("company metadata mismatch")
    out=[];seen=set()
    for v in root.iter():
        if tag(v)!="VOUCHER": continue
        if any(x is not v and tag(x)=="VOUCHER" for x in v.iter()):
            raise BackfillError("nested voucher")
        raw=scalar(v,"DATE")
        try: day=dt.datetime.strptime(raw,"%Y%m%d").date()
        except ValueError: raise BackfillError("invalid voucher date") from None
        if day.strftime("%Y%m%d")!=raw or not start<=day<=end:
            raise BackfillError("date outside approved period")
        guid=(scalar(v,"GUID") or v.get("REMOTEID","")).strip().lower()
        if not re.fullmatch(r"[a-z0-9][a-z0-9._:-]{0,299}",guid) or guid in seen:
            raise BackfillError("invalid or duplicate identity")
        seen.add(guid)
        row=voucher_payload(v,day.isoformat(),guid)
        ic={str(k).strip().lower():str(val) for k,val in (intercompany or {}).items()}
        counters={ic[e["ledger"].strip().lower()] for e in row["entries"] if e["ledger"].strip().lower() in ic and ic[e["ledger"].strip().lower()]!=company}
        if len(counters)>1: row["issues"].append("ambiguous_counter_company");row["issues"].sort()
        row["counter_company"]=next(iter(counters)) if len(counters)==1 else None
        out.append(row)
        if len(out)>expected_count: raise BackfillError("source exceeds expected count")
    if len(out)!=expected_count:
        raise BackfillError("source count mismatch")
    return out

def classification(row,mapping=None):
    kind=(mapping or {}).get(row["vtype"],BUILTINS.get(row["vtype"]))
    if row["issues"]: return "held"
    if not kind: return "unmapped"
    if kind=="financial":
        return "financial" if len(row["entries"])>=2 and any(x["amount_cents"]<0 for x in row["entries"]) else "held"
    if kind in ("inventory","order"):
        return kind if not row["entries"] and row["inventory"] else "held"
    return "held"

def batches(rows):
    part=[];size=2
    for row in rows:
        n=len(json.dumps(row,ensure_ascii=False,separators=(",",":")).encode("utf-8"))+1
        if n>MAX_BATCH_BYTES-2: raise BackfillError("single voucher exceeds batch bound")
        if part and (len(part)==MAX_BATCH or size+n>MAX_BATCH_BYTES):
            yield part;part=[];size=2
        part.append(row);size+=n
    if part: yield part

def apply_rows(cfg,headers,company,rows):
    require_activation()
    endpoint=cfg["supabase_url"].rstrip("/")+"/rest/v1/rpc/coo_backfill_apply"
    require_coo_url(endpoint)
    if company not in cfg.get("companies",[]): raise BackfillError("company not in approved config")
    stats=collections.Counter()
    for batch in batches(rows):
        result=bridge.http_json("POST",endpoint,headers,{"p_company":company,"p_rows":batch})
        if not isinstance(result,list) or len(result)!=len(batch):
            raise BackfillError("incomplete server receipt")
        expect={r["guid"] for r in batch}
        got=set()
        for item in result:
            if not isinstance(item,dict) or item.get("guid") not in expect or item["guid"] in got:
                raise BackfillError("invalid server receipt identity")
            status=item.get("status")
            if status not in ("inserted_financial","inserted_inventory","inserted_order","replayed","existing_unchanged","held"):
                raise BackfillError("unknown server receipt")
            got.add(item["guid"]);stats[status]+=1
        if got!=expect: raise BackfillError("missing server receipt")
    return dict(stats)

def read_xml(path):
    p=Path(path)
    if not p.is_absolute() or p.suffix.lower()!=".xml" or (os.name=="nt" and not re.match(r"^[A-Za-z]:[\\/]",str(p))):
        raise BackfillError("use an absolute local XML path")
    for q in (p,*p.parents):
        st=q.lstat()
        if stat.S_ISLNK(st.st_mode) or getattr(st,"st_file_attributes",0)&1024:
            raise BackfillError("linked paths refused")
    if not p.is_file(): raise BackfillError("not a regular export")
    with p.open("rb") as f: raw=f.read(MAX_XML+1)
    if not raw or len(raw)>MAX_XML: raise BackfillError("empty or oversized export")
    if raw[:2]==b"<\x00": return raw.decode("utf-16-le",errors="strict")
    if raw[:2]==b"\x00<": return raw.decode("utf-16-be",errors="strict")
    return bridge.decode(raw)

def main(argv=None):
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--xml",required=True);ap.add_argument("--company",required=True)
    ap.add_argument("--confirm-company",required=True,help="exact approved copied-company name")
    ap.add_argument("--from",dest="start",required=True);ap.add_argument("--to",dest="end",required=True)
    ap.add_argument("--expected-count",type=int,required=True)
    ap.add_argument("--apply",action="store_true",help="guarded, no activation in this release candidate")
    ap.add_argument("--config",help="approved independent COO configuration")
    args=ap.parse_args(argv)
    try:
        if args.apply: require_activation()  # before file or credential access
        if args.company!=args.confirm_company: raise BackfillError("company confirmation mismatch")
        cfg={}
        if args.config:
            with open(args.config,encoding="utf-8") as f: cfg=json.load(f)
            if args.company not in cfg.get("companies",[]): raise BackfillError("company scope mismatch")
        rows=parse_export(read_xml(args.xml),args.company,dt.date.fromisoformat(args.start),dt.date.fromisoformat(args.end),args.expected_count,cfg.get("intercompany_ledgers"))
        if not args.apply:
            print(json.dumps({"mode":"offline","counts":dict(collections.Counter(classification(r) for r in rows)),"records":len(rows)},sort_keys=True))
            return 0
        if not args.config: raise BackfillError("approved config required")
        require_coo_url(cfg["supabase_url"])
        if args.company not in cfg.get("companies",[]): raise BackfillError("company scope mismatch")
        headers=bridge.sb_login(cfg)
        print(json.dumps({"mode":"guarded","counts":apply_rows(cfg,headers,args.company,rows)},sort_keys=True))
        return 0
    except ActivationBlocked:
        print("STOP: live backfill locked pending final approval",file=sys.stderr);return 6
    except Exception:
        # Raw XML, accounting values, paths, credentials and server bodies never enter logs.
        print("STOP: backfill validation or transport failed; safe retry only after review",file=sys.stderr);return 2

if __name__=="__main__":
    sys.exit(main())
