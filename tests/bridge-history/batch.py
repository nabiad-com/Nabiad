"""Disposable-only initial backfill acceptance; no production command or credentials.
The underlying runtime is the pinned PR #14 candidate. Source XML is synthetic.
Existing rows (including deleted ones) are immutable throughout this test.
"""
import copy
import datetime
import sys
import urllib.parse
import concurrent.futures
from pathlib import Path
from unittest.mock import patch

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "tests/bridge-security"))
from sync import (api, admin, anon, CANDIDATE, call, create_identity, login, rows, sql,
                  require_fixture_url, success, denied, revoke_session_fixture)
import bridge
import coo_boundary
import mock_tally

COMPANY = "Co A"
OTHER = "Co B"
PREFIX = "synthetic-history-"
FIELDS = ("company","guid","vdate","vtype","vno","narration","amount","entries","counter_company","alter_id","cancelled","deleted")

def make_sources():
    xml_rows = []
    for i in range(1004):
        date = datetime.date(2026, 1, 1) + datetime.timedelta(days=i % 23)
        amount = 100 + i % 97
        xml_rows.append(mock_tally.voucher(
            PREFIX+str(i).zfill(4),date.strftime("%Y%m%d"),"Journal",i+1,"Synthetic journal only",
            [("Fixture debit",str(-amount)),("Fixture credit",str(amount))]))
    # Use the actual candidate parser rather than manufacturing database rows.
    candidates = bridge.parse_vouchers("<ENVELOPE>"+"".join(xml_rows)+"</ENVELOPE>", COMPANY)
    assert len(candidates)==1004 and len({x["guid"] for x in candidates})==1004
    assert all(x["company"]==COMPANY and x["amount"]>0 and sum(e["amount"] for e in x["entries"])==0 for x in candidates)
    return candidates

def equivalent(a,b):
    return all(a.get(k)==b.get(k) for k in FIELDS)

def plan(source, previous):
    if any(r["company"]!=COMPANY for r in source+previous):
        raise ValueError("wrong company")
    def index(records):
        result={}
        for record in records:
            key=record.get("guid")
            if not isinstance(key,str) or not key or key in result:
                raise ValueError("duplicate/invalid identity")
            result[key]=record
        return result
    by_id=index(previous)
    fresh=index(source)
    new=[]; unchanged=[]; held=[]
    for g,r in fresh.items():
        if g not in by_id:
            new.append(r)
        elif equivalent(by_id[g],r):
            unchanged.append(g)
        else:
            held.append(g)
    absent=[g for g in by_id if g not in fresh]
    return new,unchanged,held,absent

def mirror(token,company=COMPANY,key=None):
    # Supabase's default API max rows is 1000. Read until the last page.
    out=[]
    while True:
        query=urllib.parse.urlencode({"company":"eq."+company,"order":"guid.asc",
            "select":",".join(FIELDS)+",synced_at","limit":200,"offset":len(out)})
        page=success(call("GET","/rest/v1/tally_vouchers?"+query,token=token,key=key),"mirror readback")
        out.extend(page)
        if len(page)<200: break
    assert len({x["guid"] for x in out})==len(out),"duplicate readback"
    return out

def insert_only(token,batch):
    if not batch or len(batch)>200 or any(r["company"]!=COMPANY or r.get("deleted") for r in batch):
        raise ValueError("invalid insert-only batch")
    success(call("POST","/rest/v1/tally_vouchers?on_conflict=company,guid",batch,
        token=token,prefer="resolution=ignore-duplicates,return=minimal"),"insert-only batch")
    # Compare full intended fields after every write; conflicting concurrent
    # inserts are never overwritten nor silently counted as successful.
    current={r["guid"]:r for r in mirror(token)}
    if not all(equivalent(r,current.get(r["guid"],{})) for r in batch):
        raise ValueError("collision or orphan detected in readback")

def run():
    uid,email,pwd=create_identity("coo-ci-history")
    sql(f"DELETE FROM public.profiles WHERE id='{uid}';")
    import subprocess,os,time
    subprocess.run(["psql",os.environ["DB_URL"],"-X","-q","-v","ON_ERROR_STOP=1","-f",
                    str(root/"database/coo_bridge_security_candidate.sql")],check=True)
    sql(f"INSERT INTO public.tally_bridge_users(user_id) VALUES ('{uid}'); INSERT INTO coo_bridge_private.company_access(user_id,company) VALUES ('{uid}','{COMPANY}');")
    time.sleep(5)
    token=login(email,pwd)
    source=make_sources()
    existing=copy.deepcopy(source[:163])
    # 5 revision-only, 10 ledger-only, 2 both with changed amounts.
    for i in range(5): existing[i]["alter_id"]+=5000
    for i in range(5,15): existing[i]["entries"][0]["ledger"]="Former fixture ledger"
    for i in range(15,17):
        existing[i]["alter_id"]+=5000
        existing[i]["amount"]+=1
        existing[i]["entries"][0]["amount"]-=1
        existing[i]["entries"][1]["amount"]+=1
    deleted=copy.deepcopy(source[0]);deleted["guid"]=PREFIX+"deleted";deleted["deleted"]=True
    existing.append(deleted)
    other=copy.deepcopy(source[190]);other["company"]=OTHER
    success(call("POST","/rest/v1/tally_vouchers",existing+[other],token=admin,key=admin),"seed synthetic historical mirror")
    before=mirror(token)
    new,unchanged,held,absent=plan(source,before)
    assert (len(new),len(unchanged),len(held),len(absent))==(841,146,17,1)
    assert absent==[deleted["guid"]]
    assert len(before)==164
    # Refuse accidental duplicate or mixed-company source.
    for invalid in (source+[source[0]], source+[other]):
        try: plan(invalid,before)
        except ValueError: pass
        else: raise AssertionError("unsafe plan accepted")
    print("PASS fixture partition: 841 new, 146 unchanged, 17 quarantined, one soft-deleted retained",flush=True)
    other_before=mirror(admin,OTHER,key=admin)
    # Test conflicting insert: existing row differs from the candidate. Ignore
    # duplicates must not mutate it; readback must fail rather than report success.
    coll=copy.deepcopy(new[-1]);coll["amount"]+=99
    success(call("POST","/rest/v1/tally_vouchers",coll,token=admin,key=admin),"seed fixture collision")
    collision_before={r["guid"]:r for r in mirror(token)}[coll["guid"]]
    try: insert_only(token,[new[-1]])
    except ValueError: pass
    else: raise AssertionError("conflict incorrectly accepted")
    assert {r["guid"]:r for r in mirror(token)}[coll["guid"]]==collision_before
    # Remove only the deliberately injected disposable test row; never bridge delete.
    sql(f"DELETE FROM public.tally_vouchers WHERE company='{COMPANY}' AND guid='{coll['guid']}';")
    print("PASS conflicting existing identity held, no overwrite",flush=True)
    # Simulate process interruption after two batches, then resume from the
    # original plan without requiring a trusted local sync cursor.
    for off in (0,200): insert_only(token,new[off:off+200])
    assert len(mirror(token))==564
    for off in range(0,len(new),200): insert_only(token,new[off:off+200])
    after=mirror(token)
    assert len(after)==1005
    by_guid={r["guid"]:r for r in after}
    assert all(by_guid[r["guid"]]==r for r in before),"prior row or sync timestamp changed"
    assert all(equivalent(by_guid[r["guid"]],r) for r in new)
    assert sum(not r["deleted"] for r in after)==1004
    assert mirror(admin,OTHER,key=admin)==other_before
    print("PASS partial batch recovery, all 841 new rows, 164 existing rows byte-equivalent including sync timestamps",flush=True)
    print("PASS pagination beyond 1000 records and separate company same identity retained",flush=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(lambda _:insert_only(token,new[:200]),range(4)))
    for off in range(0,len(new),200): insert_only(token,new[off:off+200])
    assert mirror(token)==after
    print("PASS concurrent same-batch retry plus full replay, zero duplicate or overwrite",flush=True)
    denied(call("POST","/rest/v1/tally_vouchers?on_conflict=company,guid",[other],token=token,
                prefer="resolution=ignore-duplicates,return=minimal"),"cross-company insert-only request")
    revoke_session_fixture(token)
    denied(call("POST","/rest/v1/tally_vouchers?on_conflict=company,guid",new[:1],token=token,
                prefer="resolution=ignore-duplicates,return=minimal"),"revoked JWT insert-only retry")
    assert mirror(admin,key=admin)==after
    print("PASS disposable initial backfill acceptance; real data NOT tested or transferred; runtime activation remains locked",flush=True)

if __name__=="__main__":
    run()
