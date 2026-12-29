"""Full GoTrue/PostgREST acceptance in an ephemeral hosted runner, never COO live.
Only the test harness substitutes an exact loopback origin for the production guard.
No service key enters the bridge; no real Tally or posting action is invoked.
"""
import base64
import concurrent.futures
import json
import os
import pathlib
import re
import secrets
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from unittest.mock import patch

CANDIDATE = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(CANDIDATE))
import bridge
import coo_boundary
import mock_tally
from coo_boundary import isolated_open, require_coo_url

api = os.environ["API_URL"]
db = os.environ["DB_URL"]
assert re.fullmatch(r"http://(?:127\.0\.0\.1|localhost):54321", api)
assert re.fullmatch(r"postgresql://postgres:[^@]+@(?:127\.0\.0\.1|localhost):54322/postgres", db)
anon = os.environ["ANON_KEY"]
admin = os.environ["SERVICE_ROLE_KEY"]
assert anon != admin
assert os.environ.get("GITHUB_ACTIONS") == "true", "hosted isolated fixture only"

def sql(statement):
    subprocess.run(["psql", db, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-c", statement], check=True)

def call(method, path, body=None, token=None, key=None, prefer=None):
    assert path.startswith(("/auth/v1/", "/rest/v1/"))
    headers = {"apikey": key or anon, "Authorization": "Bearer " + (token or anon),
               "Content-Type": "application/json"}
    if prefer: headers["Prefer"] = prefer
    req = urllib.request.Request(api + path, data=None if body is None else json.dumps(body).encode(),
                                 method=method, headers=headers)
    # Direct test administration is independent of the bridge runtime lock.
    # Exact loopback API and path have already been validated above; no proxy,
    # redirects, external endpoints or credentials outside this disposable stack.
    u = urllib.parse.urlsplit(req.full_url)
    assert (u.scheme,u.netloc) == tuple(urllib.parse.urlsplit(api)[:2])
    assert not u.fragment and u.path.startswith(("/auth/v1/","/rest/v1/"))
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), coo_boundary.NoRedirect())
    try:
        with opener.open(req, timeout=40) as response:
            data = response.read()
            return response.status, json.loads(data) if data else None
    except urllib.error.HTTPError as exc:
        # Never print token, credential, response or raw financial payload.
        return exc.code, None

def success(res, label):
    assert 200 <= res[0] < 300, f"{label}: HTTP {res[0]}"
    return res[1]

def denied(res, label):
    assert res[0] in (401, 403), f"{label}: expected denial, got HTTP {res[0]}"
    print("PASS", label, flush=True)

def create_identity(name):
    pwd = secrets.token_urlsafe(32) + "Aa1!"
    email = name + "@example.test"
    data = success(call("POST", "/auth/v1/admin/users", {"email":email,"password":pwd,"email_confirm":True},
                        token=admin,key=admin), "create synthetic identity")
    uid=data["id"]
    assert re.fullmatch(r"[a-f0-9-]{36}", uid)
    return uid,email,pwd

def login(email,pwd):
    data=success(call("POST","/auth/v1/token?grant_type=password",{"email":email,"password":pwd}),"password login")
    return data["access_token"]

def rows(token, path):
    return success(call("GET", "/rest/v1/"+path, token=token), "select "+path.split("?")[0])

def revoke_session_fixture(token):
    # Decode only to locate the synthetic session row; Auth/PostgREST validates
    # the actual signed token. Never print JWT or session ID.
    payload=token.split(".")[1]
    claims=json.loads(base64.urlsafe_b64decode(payload+"="*(-len(payload)%4)))
    sid=claims["session_id"]
    assert re.fullmatch(r"[a-f0-9-]{36}",sid)
    sql(f"DELETE FROM auth.sessions WHERE id='{sid}';")
    return sid

def require_fixture_url(url):
    u=urllib.parse.urlsplit(url)
    assert (u.scheme,u.netloc)==tuple(urllib.parse.urlsplit(api)[:2])
    assert not u.fragment and (u.path=="/auth/v1/token" or u.path.startswith("/rest/v1/"))
    return url

def run():
    # Guard remains unchanged; demonstrate local URL refused outside test scope.
    try: require_coo_url(api)
    except ValueError: print("PASS unchanged production endpoint guard rejects fixture URL", flush=True)
    else: raise AssertionError("production guard accepted fixture URL")
    uid,email,password=create_identity("coo-ci-bridge")
    other,other_email,other_password=create_identity("coo-ci-unregistered")
    # Existing auth hook provisions a profile; synthetic admin fixture removes it
    # to model the documented dedicated profile-less bridge account.
    sql(f"DELETE FROM public.profiles WHERE id = '{uid}'; INSERT INTO public.tally_bridge_users(user_id) VALUES ('{uid}');")
    token=login(email,password)
    bad=login(other_email,other_password)
    wrong_login=call("POST","/auth/v1/token?grant_type=password",{"email":email,"password":"incorrect-synthetic-password"})
    assert wrong_login[0] in (400,401,403)
    print("PASS incorrect password refused",flush=True)
    assert rows(token,"profiles?id=eq."+uid)==[], "registered identity must be profile-less"
    sample={"company":"Co A","guid":"denied-test","vdate":"2026-11-02","amount":0,"entries":[]}
    denied(call("POST","/rest/v1/tally_vouchers",sample), "anonymous mirror insert")
    denied(call("POST","/rest/v1/tally_vouchers",sample,token=bad), "unregistered JWT mirror insert")
    denied(call("POST","/rest/v1/tally_vouchers",sample,token="invalid.jwt.token"), "invalid JWT mirror insert")
    denied(call("POST","/rest/v1/tally_bridge_users",{"user_id":other},token=bad), "self-registration")
    sql("INSERT INTO public.accounts(code,holder) VALUES ('COO-CI-SYNTHETIC','Synthetic only');")
    assert rows(token,"accounts?select=code&code=eq.COO-CI-SYNTHETIC")==[], "Bridge can read app accounts"
    print("PASS bridge cannot read ordinary app accounts",flush=True)
    # Check the original policies rather than silently assuming a company ACL.
    wrong={"company":"Co B","guid":"scope-probe","vdate":"2026-11-02","amount":0,"entries":[]}
    scope=call("POST","/rest/v1/tally_vouchers",wrong,token=token)
    print("BASELINE company scope HTTP",scope[0],flush=True)
    # Apply test-only candidate boundary inside this disposable stack.
    if 200<=scope[0]<300:
        print("FINDING baseline bridge registration permits another company",flush=True)
    else:
        assert scope[0] in (401,403)
    sql("DELETE FROM public.tally_vouchers WHERE company='Co B' AND guid='scope-probe';")
    revoke_session_fixture(token)
    stale={"company":"Co A","guid":"stale-session-probe","vdate":"2026-11-02","amount":0}
    stale_result=call("POST","/rest/v1/tally_vouchers",stale,token=token)
    print("BASELINE revoked-session JWT HTTP",stale_result[0],flush=True)
    if 200<=stale_result[0]<300:
        print("FINDING baseline bridge policy trusts existing JWT after session revocation",flush=True)
    else:
        assert stale_result[0] in (401,403)
    sql("DELETE FROM public.tally_vouchers WHERE guid='stale-session-probe';")
    token=login(email,password)
    sql(f"DELETE FROM public.tally_bridge_users WHERE user_id='{uid}';")
    proposal=pathlib.Path(__file__).resolve().parents[2]/"database/coo_bridge_security_candidate.sql"
    subprocess.run(["psql",db,"-X","-q","-v","ON_ERROR_STOP=1","-f",str(proposal)],check=True)
    sql(f"INSERT INTO public.tally_bridge_users(user_id) VALUES ('{uid}'); INSERT INTO coo_bridge_private.company_access(user_id,company) VALUES ('{uid}','Co A');")
    import time
    time.sleep(5)
    denied(call("GET","/rest/v1/accounts?select=code",token=token),"registered bridge outside mirror endpoint")
    denied(call("POST","/rest/v1/rpc/is_tally_bridge",{},token=token),"registered bridge RPC access")
    assert rows(bad,"tally_vouchers?select=guid")==[]
    print("PASS unregistered identity still cannot read mirror",flush=True)
    denied(call("POST","/rest/v1/tally_vouchers",wrong,token=token), "candidate other-company mirror insert")
    sql("INSERT INTO public.tally_vouchers(company,guid,vdate,amount) VALUES ('Co B','scope-existing','2026-11-02',17);")
    assert not rows(token,"tally_vouchers?company=eq.Co%20B")
    call("PATCH","/rest/v1/tally_vouchers?company=eq.Co%20B&guid=eq.scope-existing",{"amount":99},token=token)
    observed=success(call("GET","/rest/v1/tally_vouchers?company=eq.Co%20B&guid=eq.scope-existing&select=amount",token=admin,key=admin),"fixture verification")
    assert len(observed)==1 and float(observed[0]["amount"])==17
    print("PASS candidate denies cross-company read and update",flush=True)
    for table,payload in [
        ("tally_ledgers",{"company":"Co B","name":"Scope probe"}),
        ("tally_groups",{"company":"Co B","name":"Scope probe"}),
        ("tally_stock",{"company":"Co B","as_of":"2026-11-30","value":0}),
        ("tally_sync_runs",{"company":"Co B","kind":"daybook","ok":True})
    ]:
        denied(call("POST","/rest/v1/"+table,payload,token=token), "candidate other-company "+table)
    # Actual bridge runtime consumes synthetic Tally XML and syncs local PostgREST.
    # Keep a positive voucher on the day of the deletion; the new runtime
    # deliberately refuses to delete every voucher on a wholly empty day.
    mock_tally.VOUCHERS.append(mock_tally.voucher("g-2-extra","20261104","Journal",4,"Synthetic same day",[("Cash","-10"),("Test Party &amp; Co","10")]))
    server, handler=mock_tally.start()
    local_tally=f"http://127.0.0.1:{server.server_address[1]}"
    assert server.server_address[1] != 9000
    def guard_transport(req,timeout):
        u=urllib.parse.urlsplit(req.full_url)
        assert f"{u.scheme}://{u.netloc}" in (api,local_tally)
        return isolated_open(req,timeout)
    os.environ["TALLY_BRIDGE_EMAIL"]=email
    os.environ["TALLY_BRIDGE_PASSWORD"]=password
    try:
        with tempfile.TemporaryDirectory() as tmp, patch.object(coo_boundary,"LIVE_ACTIVATION_APPROVED",True), patch.object(bridge,"require_coo_url",require_fixture_url), patch.object(bridge,"isolated_open",guard_transport):
            p=pathlib.Path(tmp)
            cfg={"tally_url":local_tally,"companies":["Co A"],"start_date":"2026-11-01",
                 "supabase_url":api,"supabase_anon_key":anon,"pause_seconds":0,
                 "stock_snapshot":True,"distribution_posting_enabled":False,
                 "cashbank_posting_enabled":False,"party_ledger_create_enabled":False}
            (p/"config.json").write_text(json.dumps(cfg))
            args=["--config",str(p/"config.json"),"--out",tmp,"--state",str(p/"state.json"),
                  "--upload","--company","Co A","--from","2026-11-01","--to","2026-11-14","--today","2026-12-02"]
            def sync(): assert bridge.main(args)==0, "actual bridge sync failed"
            def mirror(): return rows(token,"tally_vouchers?company=eq.Co%20A&select=guid,vdate,amount,entries,deleted,cancelled&order=guid")
            sync()
            baseline=mirror()
            assert len(baseline)==4 and [r["guid"] for r in baseline]==["g-1","g-2","g-2-extra","g-3"]
            assert float(baseline[0]["amount"])==1500 and baseline[3]["cancelled"]
            assert len(rows(token,"tally_ledgers?company=eq.Co%20A"))==3
            assert len(rows(token,"tally_groups?company=eq.Co%20A"))==4
            assert len(rows(token,"tally_stock?company=eq.Co%20A"))==1
            print("PASS actual bridge XML -> GoTrue JWT -> PostgREST ledgers/groups/stock/vouchers",flush=True)
            sync(); assert mirror()==baseline
            print("PASS deterministic repeated sync, no duplicate GUIDs",flush=True)
            handler.drop={"g-2"}; sync()
            assert [r["guid"] for r in mirror() if r["deleted"]]==["g-2"]
            handler.drop=set(); sync(); assert mirror()==baseline
            print("PASS soft deletion and restoration on reread",flush=True)
            handler.drop={"g-1","g-2","g-2-extra","g-3"}; sync(); assert mirror()==baseline
            handler.drop=set()
            print("PASS mass disappearance guard",flush=True)
            # Same-key concurrent requests with separate HTTP connections. No simultaneous
            # writer on a real workstation; exercise the database unique key directly.
            dup={"company":"Co A","guid":"race","vdate":"2026-11-14","amount":42,"entries":[]}
            def upsert(_): return call("POST","/rest/v1/tally_vouchers?on_conflict=company,guid",[dup],token=token,prefer="resolution=merge-duplicates,return=minimal")
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                codes=[res[0] for res in pool.map(upsert,range(16))]
            assert all(200<=c<300 for c in codes),f"concurrent codes {codes}"
            assert len(rows(token,"tally_vouchers?company=eq.Co%20A&guid=eq.race"))==1
            print("PASS 16 concurrent same-key upserts, one database row",flush=True)
            # RLS DELETE may return success with zero affected rows; verify row survives.
            call("DELETE","/rest/v1/tally_vouchers?company=eq.Co%20A&guid=eq.race",token=token)
            assert len(rows(token,"tally_vouchers?company=eq.Co%20A&guid=eq.race"))==1
            print("PASS hard-delete ineffective",flush=True)
            assert not rows(bad,"tally_vouchers?select=guid")
            print("PASS unregistered identity cannot read mirror",flush=True)
            runs=rows(token,"tally_sync_runs?company=eq.Co%20A")
            assert len(runs)==5 and all(r["ok"] for r in runs)
            assert all("<TALLYREQUEST>Export</TALLYREQUEST>" in req for req in handler.log)
            print("PASS sync run audit and export-only requests",flush=True)
    finally:
        server.shutdown(); server.server_close()
        os.environ.pop("TALLY_BRIDGE_EMAIL",None);os.environ.pop("TALLY_BRIDGE_PASSWORD",None)
    revoke_session_fixture(token)
    denied(call("POST","/rest/v1/tally_vouchers",sample,token=token), "candidate revoked session rejects existing JWT")
    token=login(email,password)
    sql(f"DELETE FROM public.tally_bridge_users WHERE user_id='{uid}';")
    denied(call("POST","/rest/v1/tally_vouchers",sample,token=token), "revoked bridge registration rejects existing JWT")
    print("PASS disposable sync acceptance; candidate not a production migration",flush=True)

if __name__=="__main__": run()
