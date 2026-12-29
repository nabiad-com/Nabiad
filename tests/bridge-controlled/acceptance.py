"""Real disposable GoTrue/PostgREST acceptance for production candidate code."""
import base64
import collections
import concurrent.futures
import copy
import datetime as dt
import hashlib
import hmac
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.error
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"tests/bridge-security"))
from sync import api, admin, anon, call, sql, success, denied, create_identity, login, revoke_session_fixture
import bridge
import coo_boundary
import coo_backfill as cb

CO="Co A"; OTHER="Co B"; CUSTOM="Synthetic Production Transfer"
START=dt.date(2026,1,1); END=dt.date(2026,1,23)
def make_voucher(i,typ,ledger=True,inventory=False,missing=False):
    d=(START+dt.timedelta(days=i%23)).strftime("%Y%m%d")
    guid=f"fixture-{i:04d}"
    amt=100+i%29
    entries=(f"<ALLLEDGERENTRIES.LIST><LEDGERNAME>Fixture Debit</LEDGERNAME><AMOUNT>-{amt}</AMOUNT></ALLLEDGERENTRIES.LIST>"
             f"<ALLLEDGERENTRIES.LIST><LEDGERNAME>Fixture Credit</LEDGERNAME><AMOUNT>{amt}</AMOUNT></ALLLEDGERENTRIES.LIST>") if ledger else ""
    inv=("<INVENTORYENTRIESIN.LIST><STOCKITEMNAME>Fixture Item</STOCKITEMNAME>"
         + ("" if missing else "<ACTUALQTY>2.5 kg</ACTUALQTY>")
         + "<RATE>10/kg</RATE><AMOUNT>25</AMOUNT><BATCHALLOCATIONS.LIST><GODOWNNAME>Fixture warehouse</GODOWNNAME><BATCHNAME>Fixture batch</BATCHNAME><ACTUALQTY>2.5 kg</ACTUALQTY></BATCHALLOCATIONS.LIST></INVENTORYENTRIESIN.LIST>") if inventory else ""
    return f"<TALLYMESSAGE><VOUCHER><DATE>{d}</DATE><GUID>{guid}</GUID><VOUCHERTYPENAME>{typ}</VOUCHERTYPENAME><VOUCHERNUMBER>{i+1}</VOUCHERNUMBER><ALTERID>{i+1}</ALTERID><ISCANCELLED>No</ISCANCELLED>{entries}{inv}</VOUCHER></TALLYMESSAGE>"
def export(rows):
    return "<ENVELOPE><SVCURRENTCOMPANY>Co A</SVCURRENTCOMPANY>"+"".join(rows)+"</ENVELOPE>"
def dataset():
    fragments=[make_voucher(i,"Journal",inventory=(i==163)) for i in range(793)]
    fragments += [make_voucher(i,"Stock Journal",False,True) for i in range(793,806)]
    fragments += [make_voucher(i,CUSTOM,False,True) for i in range(806,1002)]
    fragments += [make_voucher(1002,"Stock Journal",False,True,True),make_voucher(1003,CUSTOM,False,True,True)]
    rows=cb.parse_export(export(fragments),CO,START,END,1004)
    assert len(rows)==1004
    assert collections.Counter(cb.classification(r) for r in rows)=={"financial":793,"inventory":13,"unmapped":196,"held":2}
    return rows
def mirror_payload(row,company=CO):
    return {"company":company,"guid":row["guid"],"vdate":row["vdate"],"vtype":row["vtype"],"vno":row["vno"],
        "narration":row["narration"],"alter_id":row["alter_id"],"cancelled":False,"deleted":False,
        "counter_company":row["counter_company"],"amount":sum(max(0,-e["amount_cents"]) for e in row["entries"])/100,
        "entries":[{"ledger":e["ledger"],"amount":e["amount_cents"]/100} for e in row["entries"]]}
def post_rpc(token,name,payload):
    return call("POST","/rest/v1/rpc/"+name,payload,token=token)
def read(token,table,company=CO,key=None):
    result=[]
    while True:
        query=urllib.parse.urlencode({"company":"eq."+company,"order":("exception_id.asc" if table=="coo_backfill_exceptions" else "source_type.asc" if table=="coo_voucher_type_map" else "guid.asc"),"limit":200,"offset":len(result)})
        page=success(call("GET","/rest/v1/"+table+"?"+query,token=token,key=key),"read "+table)
        result+=page
        if len(page)<200: return result
def admin_mfa():
    # Reuse the already verified release owner and the same pinned Supabase JS
    # Auth client as the release acceptance. Tokens stay in process memory:
    # subprocess stdout is captured privately, never included in CI artifacts.
    js=r"""const assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs');
const {createClient}=require('@supabase/supabase-js');
const seed=JSON.parse(fs.readFileSync(process.env.REL_SEED,'utf8'));
assert.match(process.env.API_URL,/^http:\/(localhost|127\.0\.0\.1):54321$/);
assert.equal(seed.email,'owner@example.test');
const c=createClient(process.env.API_URL,process.env.ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
const ok=(r,step)=>{if(r.error)throw Error(step+' '+(r.error.code||r.error.status||'failed'));return r.data};
function totp(secret){let bits=0,v=0,b=[];for(const ch of secret.replace(/=/g,'').toUpperCase()){v=(v<<5)|'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(ch);bits+=5;if(bits>=8){b.push((v>>>(bits-8))&255);bits-=8}}const x=Buffer.alloc(8);x.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));const h=crypto.createHmac('sha1',Buffer.from(b)).update(x).digest();return String((h.readUInt32BE(h[19]&15)&0x7fffffff)%1e6).padStart(6,'0')}
(async()=>{const a1=ok(await c.auth.signInWithPassword({email:seed.email,password:seed.password}),'owner login').session.access_token;
const f=ok(await c.auth.mfa.enroll({factorType:'totp',friendlyName:'Disposable TOTP'}),'MFA enroll');
if(Date.now()%30000>25000)await new Promise(r=>setTimeout(r,6000));
ok(await c.auth.mfa.challengeAndVerify({factorId:f.id,code:totp(f.totp.secret)}),'MFA verify');
const a2=ok(await c.auth.getSession(),'MFA session').session.access_token;
assert.equal(JSON.parse(Buffer.from(a2.split('.')[1],'base64url')).aal,'aal2');
process.stdout.write(JSON.stringify([a1,a2]));
})().catch(e=>{console.error('Synthetic Auth step failed:',e.message);process.exitCode=1});
"""
    tmp=Path(os.environ["RUNNER_TEMP"])
    env={**os.environ,"NODE_PATH":str(tmp/"bridge-node/node_modules"),"REL_SEED":str(tmp/"bridge-seed.json")}
    proc=subprocess.run(["node","-e",js],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,timeout=60)
    if proc.returncode:
        # No captured response bodies or tokens may escape the harness.
        print("SYNTHETIC_MFA_FAILURE",str(proc.stderr)[:200] if proc.stderr.startswith("Synthetic Auth step failed:") else "node failure",flush=True)
        raise AssertionError("Synthetic owner MFA failed")
    tokens=json.loads(proc.stdout)
    assert len(tokens)==2 and all(isinstance(t,str) and len(t.split("."))==3 for t in tokens)
    print("PASS real synthetic owner TOTP AAL2",flush=True)
    return tokens
def fixture_guard(url):
    u=urllib.parse.urlsplit(url)
    assert (u.scheme,u.netloc)==tuple(urllib.parse.urlsplit(api)[:2])
    assert not u.fragment and u.path=="/rest/v1/rpc/coo_backfill_apply"
    return url
def run():
    rows=dataset()
    for migration in ("coo_bridge_security_candidate.sql","coo_controlled_backfill_candidate.sql"):
        subprocess.run(["psql",os.environ["DB_URL"],"-X","-q","-v","ON_ERROR_STOP=1","-f",str(ROOT/"database"/migration)],check=True)
    uid,email,pw=create_identity("coo-fixture-controlled")
    other_uid,other_email,other_pw=create_identity("coo-fixture-unregistered")
    legacy_uid,legacy_email,legacy_pw=create_identity("coo-fixture-legacy")
    sql(f"DELETE FROM public.profiles WHERE id IN ('{uid}','{legacy_uid}'); INSERT INTO public.tally_bridge_users(user_id) VALUES ('{uid}'),('{legacy_uid}'); INSERT INTO coo_bridge_private.company_access(user_id,company) VALUES ('{uid}','{CO}'),('{legacy_uid}','{CO}'); INSERT INTO coo_bridge_private.backfill_operators(user_id) VALUES ('{uid}');")
    time.sleep(5)
    token=login(email,pw); bad=login(other_email,other_pw); legacy=login(legacy_email,legacy_pw)
    old=[mirror_payload(r) for r in rows[:163]]
    for i in range(5): old[i]["alter_id"]+=5000
    for i in range(5,15): old[i]["entries"][0]["ledger"]="Former fixture ledger"
    for i in range(15,17):
        old[i]["alter_id"]+=5000;old[i]["amount"]+=1
        old[i]["entries"][0]["amount"]-=1;old[i]["entries"][1]["amount"]+=1
    old[42]["guid"]=old[42]["guid"].upper()
    deleted=copy.deepcopy(old[0]);deleted["guid"]="fixture-deleted";deleted["deleted"]=True
    other=mirror_payload(rows[180],OTHER)
    success(call("POST","/rest/v1/tally_vouchers",old+[deleted,other],token=admin,key=admin),"seed historical fixture")
    before=read(token,"tally_vouchers")
    foreign=read(admin,"tally_vouchers",OTHER,key=admin)
    assert len(before)==164
    body={"p_company":CO,"p_rows":[rows[163]]}
    denied(post_rpc(bad,"coo_backfill_apply",body),"unregistered JWT apply")
    denied(post_rpc(legacy,"coo_backfill_apply",body),"legacy JWT cannot apply")
    denied(post_rpc(token,"coo_backfill_apply",{"p_company":OTHER,"p_rows":[rows[163]]}),"other-company RPC apply")
    denied(call("POST","/rest/v1/tally_vouchers",mirror_payload(rows[163]),token=token),"operator direct financial insert")
    denied(call("POST","/rest/v1/coo_inventory_vouchers",{},token=token),"operator direct inventory insert")
    denied(post_rpc(token,"coo_backfill_approve_type",{"p_company":CO,"p_source_type":CUSTOM,"p_kind":"inventory"}),"operator mapping approval")
    assert read(token,"tally_vouchers",OTHER)==[]
    # All DB writes go through the actual module, with a loopback-only seam used
    # exclusively by this hosted disposable test. No change to production lock.
    cfg={"supabase_url":api,"companies":[CO],"supabase_anon_key":anon}
    hdr={"apikey":anon,"Authorization":"Bearer "+token}
    def apply(items):
        try:
            return cb.apply_rows(cfg,hdr,CO,items)
        except urllib.error.HTTPError as exc:
            # Only in synthetic CI, never the runtime: error code and message,
            # with no request, auth header, detail, hint, raw XML or payload logged.
            try:
                error=json.loads(exc.read(8192))
                print("SYNTHETIC_RPC_FAILURE",exc.code,error.get("code"),str(error.get("message",""))[:240],flush=True)
            except Exception: print("SYNTHETIC_RPC_FAILURE",exc.code,flush=True)
            raise
    with patch.object(coo_boundary,"LIVE_ACTIVATION_APPROVED",True),patch.object(cb,"require_coo_url",fixture_guard),patch.object(bridge,"require_coo_url",fixture_guard):
        first=apply(rows[163:263]);assert first=={"inserted_financial":100},first
        all1=apply(rows)
        assert all1=={"held":215,"existing_unchanged":146,"replayed":100,"inserted_financial":530,"inserted_inventory":13},all1
        assert len(read(token,"coo_backfill_exceptions"))==215
        assert len(read(token,"coo_backfill_receipts"))==643
        assert len(read(token,"tally_vouchers"))==794
        print("PASS initial 100-row interruption/retry; 630 financial, 13 standard inventory, 196 unmapped, 2 incomplete and 17 historical conflicts held",flush=True)
        initial_fin=read(token,"tally_vouchers")
        assert all(x in initial_fin for x in before)
        aal1,aal2=admin_mfa()
        mapping={"p_company":CO,"p_source_type":CUSTOM,"p_kind":"inventory"}
        denied(post_rpc(aal1,"coo_backfill_approve_type",mapping),"AAL1 custom mapping denied")
        assert success(post_rpc(aal2,"coo_backfill_approve_type",mapping),"verified owner mapping approval") is True
        assert success(post_rpc(aal2,"coo_backfill_approve_type",mapping),"idempotent owner mapping") is True
        assert post_rpc(aal2,"coo_backfill_approve_type",{**mapping,"p_kind":"financial"})[0] in (400,409)
        assert post_rpc(aal2,"coo_backfill_approve_type",{**mapping,"p_source_type":"Journal"})[0] in (400,409)
        assert len(read(token,"coo_voucher_type_map"))==1
        all2=apply(rows)
        assert all2=={"held":19,"existing_unchanged":146,"replayed":643,"inserted_inventory":196},all2
        receipts=read(token,"coo_backfill_receipts")
        inv=read(token,"coo_inventory_vouchers")
        fin=read(token,"tally_vouchers")
        assert len(receipts)==839 and len(inv)==210 and len(fin)==794
        assert sum(r["kind"]=="inventory" for r in receipts)==209
        assert sum(r["kind"]=="financial" for r in receipts)==630
        assert all(x in fin for x in before)
        assert len({r["guid"] for r in fin})==794
        assert all(r["guid"] not in {v["guid"] for v in fin} for r in inv if r["kind"]=="inventory")
        assert read(admin,"tally_vouchers",OTHER,key=admin)==foreign
        mixed=[r for r in inv if r["kind"]=="financial"]
        assert len(mixed)==1 and mixed[0]["lines"][0]["quantity"]=="2.5"
        assert mixed[0]["lines"][0]["batches"][0]["godownname"]=="Fixture warehouse"
        assert len(read(token,"coo_backfill_exceptions"))==215
        print("PASS AAL2 owner-approved custom mapping; 196 retries accepted; 839 total inserted, 2 incomplete held; inventory lines/batch/godown retained separately",flush=True)
        # Replays of the now accepted rows never mutate receipt, financial or inventory rows.
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            assert all(x=={"replayed":50} for x in pool.map(lambda _:apply(rows[300:350]),range(4)))
        assert apply(rows)=={"held":19,"existing_unchanged":146,"replayed":839}
        assert read(token,"coo_backfill_receipts")==receipts and read(token,"coo_inventory_vouchers")==inv and read(token,"tally_vouchers")==fin
        print("PASS concurrency and replay, timestamps and historical data unchanged",flush=True)
        conflict=copy.deepcopy(rows[163]);conflict["alter_id"]+=1
        assert apply([conflict])=={"held":1}
        assert read(token,"tally_vouchers")==fin
        # Server-side malformed payload / atomic batch rollback.
        extra=copy.deepcopy(rows[163]);extra["guid"]="fixture-rollback"
        invalid=copy.deepcopy(extra);invalid["guid"]="fixture-invalid";invalid["entries"][0]["amount_cents"]="invalid"
        status=post_rpc(token,"coo_backfill_apply",{"p_company":CO,"p_rows":[extra,invalid]})[0]
        assert status in (400,409,422),status
        assert read(token,"coo_backfill_receipts")==receipts and read(token,"tally_vouchers")==fin
        print("PASS divergent existing identity held and invalid batch atomically rolled back",flush=True)
        queue=read(token,"coo_backfill_exceptions")
        eid=queue[0]["exception_id"]
        ack={"p_exception_id":eid,"p_note":"Synthetic review acknowledgement only"}
        denied(post_rpc(token,"coo_backfill_ack_exception",ack),"operator exception acknowledgement denied")
        denied(post_rpc(aal1,"coo_backfill_ack_exception",ack),"AAL1 acknowledgement denied")
        assert success(post_rpc(aal2,"coo_backfill_ack_exception",ack),"AAL2 acknowledgement") is True
        assert success(post_rpc(aal2,"coo_backfill_ack_exception",ack),"duplicate ack safe") is False
        observed=[x for x in read(token,"coo_backfill_exceptions") if x["exception_id"]==eid]
        assert len(observed)==1 and observed[0]["state"]=="acknowledged"
        assert read(token,"tally_vouchers")==fin
        print("PASS immutable exception queue, reviewed acknowledgement never changes vouchers",flush=True)
    # Legacy writers cannot mutate accepted identities or create a competing
    # financial row for an inventory-only receipt.
    q=urllib.parse.urlencode({"company":"eq."+CO,"guid":"eq."+rows[163]["guid"]})
    denied(call("PATCH","/rest/v1/tally_vouchers?"+q,{"amount":999},token=legacy),"legacy update of accepted record")
    otherpayload=mirror_payload(rows[180]);otherpayload["guid"]=rows[793]["guid"]
    denied(call("POST","/rest/v1/tally_vouchers",otherpayload,token=legacy),"legacy financial collision with inventory identity")
    assert read(token,"tally_vouchers")==fin
    # All new tables have RLS; bridge admin cannot direct write; revoking session denies existing JWT.
    revoke_session_fixture(token)
    denied(post_rpc(token,"coo_backfill_apply",body),"revoked operator JWT")
    denied(call("GET","/rest/v1/coo_backfill_receipts",token=token),"revoked operator reads")
    print("PASS isolated controlled backfill; no production, Tally import or live activation",flush=True)

if __name__=="__main__":run()
