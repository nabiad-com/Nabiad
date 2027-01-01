"""Disposable-only combined release regression. No production endpoints/real data."""
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
assert os.environ.get("GITHUB_ACTIONS") == "true"
assert re.fullmatch(r"http://(?:127\.0\.0\.1|localhost):54321", os.environ["API_URL"])
assert re.fullmatch(r"postgresql://postgres:[^@]+@(?:127\.0\.0\.1|localhost):54322/postgres", os.environ["DB_URL"])
assert Path(sys.argv[1]).resolve() == ROOT / "tools/tally-bridge"
sys.path.insert(0, str(ROOT / "tests/bridge-controlled"))
import release_acceptance as release

a = release.a
DB = os.environ["DB_URL"]

def scalar(query):
    return subprocess.check_output(["psql", DB, "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", query], text=True).strip()

def apply_candidate(check=True):
    p = subprocess.run(["psql", DB, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-f",
                        str(ROOT / "database/coo_cashbook_session_hardening_candidate.sql")],
                       capture_output=True, text=True)
    if check and p.returncode:
        print("CASHBOOK CANDIDATE ERROR", *[line for line in p.stderr.splitlines() if "ERROR:" in line][:4], flush=True)
        raise AssertionError("candidate migration failed")
    return p.returncode

def claims(token):
    part = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))

def ident(value):
    assert re.fullmatch(r"[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}", value)
    return value

def session(token):
    return ident(claims(token)["session_id"])

def identity(name, role, active=True):
    assert role in ("staff", "sales", "boss")
    uid, email, password = a.create_identity("coo-cash-fixture-" + name)
    ident(uid)
    a.sql(f"UPDATE public.profiles SET role='{role}', active={'true' if active else 'false'}, edit_days=7, module_access=NULL WHERE id='{uid}'")
    return uid, email, password

def login(who):
    return a.login(who[1], who[2])

def enroll(token):
    def post(path, body):
        return a.success(a.call("POST", "/auth/v1/factors" + path, body, token=token), "synthetic MFA")
    enrolled = post("", {"factor_type":"totp","friendly_name":"Disposable fixture","issuer":"COO CI"})
    fid = ident(enrolled["id"])
    challenge = post(f"/{fid}/challenge", {})
    if time.time() % 30 > 25:
        time.sleep(6)
    secret = enrolled["totp"]["secret"].upper()
    digest = hmac.new(base64.b32decode(secret + "=" * (-len(secret) % 8)),
                      struct.pack(">Q", int(time.time()) // 30), hashlib.sha1).digest()
    off = digest[-1] & 15
    code = str((struct.unpack(">I", digest[off:off+4])[0] & 0x7fffffff) % 1000000).zfill(6)
    verified = post(f"/{fid}/verify", {"challenge_id":challenge["id"],"code":code})["access_token"]
    assert claims(verified)["aal"] == "aal2"
    return verified, fid

def one(value):
    if isinstance(value, list):
        assert len(value) == 1
        value = value[0]
    assert isinstance(value, dict)
    return value

def rpc(token, name, payload):
    return a.post_rpc(token, name, payload)

def positive(token, name, payload, label):
    return one(a.success(rpc(token, name, payload), label))

def refuse(token, name, payload, label, anon=False):
    result = rpc(token, name, payload)
    assert result[0] in ((401,403,404) if anon else (401,403)), f"{label}/{name}: HTTP {result[0]}"
    print("PASS denied", label, name, flush=True)

def check_matrix(aal1, aal2):
    # Scope is an empty synthetic current date; never select real Tally records.
    day = scalar("SELECT (now() AT TIME ZONE 'Asia/Dhaka')::date")
    assert re.fullmatch(r"\d{4}-\d{2}-\d{2}", day)
    assert scalar(f"SELECT count(*) FROM public.cashbook_days WHERE date='{day}'") == "0"
    ref = "COO-SEC-FIXTURE"
    a.sql(f"INSERT INTO public.cash_tally_vouchers(date,type,ref,ledger,amount,report_ledger) VALUES ('{day}','receipt','{ref}','Synthetic ledger',10,'Synthetic ledger')")
    # Verify exact ownership/ACL/definition preserved on migration and reapply.
    acl_query = """SELECT md5(string_agg(oid::text||'|'||proowner::text||'|'||coalesce(proacl::text,'')||'|'||proconfig::text,';' ORDER BY oid))
      FROM pg_proc WHERE oid IN ('public.cashbook_write(date,timestamptz,text,text,integer,jsonb)'::regprocedure,
      'public.cashbook_edit_imported(date,text,text,timestamptz,jsonb)'::regprocedure)"""
    acl = scalar(acl_query)
    assert acl
    apply_candidate()
    assert scalar(acl_query) == acl
    apply_candidate()
    assert scalar(acl_query) == acl
    print("PASS migration twice; owners, signatures, ACL, search path unchanged", flush=True)
    time.sleep(3)

    staff = identity("staff", "staff")
    stranger = identity("other", "staff")
    sales = identity("sales", "sales")
    boss = identity("boss", "boss")
    staff_token, other_token, sales_token, boss_aal1 = map(login, (staff, stranger, sales, boss))
    boss_aal2, _ = enroll(boss_aal1)
    assert a.success(rpc(boss_aal2,"my_role",{}),"verified boss") == "boss"
    assert a.success(rpc(staff_token,"my_role",{}),"verified staff") == "staff"
    assert a.success(rpc(aal2,"my_role",{}),"verified admin") == "admin"
    def book_payload(version=None, action="add", index=None, amount=10):
        return {"p_date":day,"p_version":version,"p_action":action,"p_side":"r","p_index":index,
                "p_data":{"n":"Synthetic receipt","a":amount}}
    def import_payload(version=None, amount=11):
        return {"p_date":day,"p_type":"receipt","p_ref":ref,"p_version":version,
                "p_data":{"n":"Synthetic correction","a":amount}}
    def snapshot():
        return scalar(f"""SELECT md5(
          coalesce((SELECT row_to_json(d)::text FROM public.cashbook_days d WHERE date='{day}'),'') ||
          coalesce((SELECT row_to_json(v)::text FROM public.cash_tally_vouchers v WHERE date='{day}' AND ref='{ref}'),'') ||
          (SELECT count(*)::text FROM public.audit_log WHERE tbl IN ('cashbook_days','cash_tally_vouchers')))""")
    def negative_pair(token,label,version=None,import_version=None,anon=False):
        before=snapshot()
        refuse(token,"cashbook_write",book_payload(version),label,anon)
        refuse(token,"cashbook_edit_imported",import_payload(import_version),label,anon)
        assert snapshot()==before, label + ": data/audit changed"

    negative_pair(None,"anonymous",anon=True)
    parts=aal2.split(".")
    sig=parts[2]
    negative_pair(".".join(parts[:2]+[("A" if sig[0]!="A" else "B")+sig[1:]]),"tampered signed JWT")
    negative_pair(aal1,"real admin AAL1")
    negative_pair(boss_aal1,"boss AAL1")
    negative_pair(boss_aal2,"verified boss AAL2: read only")
    negative_pair(sales_token,"sales")
    # Explicit module denial applies even to a valid staff session.
    a.sql(f"""UPDATE public.profiles SET module_access='{{"cash":{{"entry":false,"edit":false}}}}'::jsonb WHERE id='{stranger[0]}'""")
    negative_pair(other_token,"staff explicit cash deny")
    a.sql(f"UPDATE public.profiles SET module_access=NULL, active=false WHERE id='{stranger[0]}'")
    negative_pair(other_token,"inactive staff")
    # Deactivation itself revokes sessions. Start a fresh signed session for
    # each independent ban/expiration check; never treat a missing row as proof
    # that its expiry field was tested.
    a.sql(f"UPDATE public.profiles SET active=true WHERE id='{stranger[0]}'")
    other_token=login(stranger)
    sid_other=session(other_token)
    assert scalar(f"SELECT count(*) FROM auth.sessions WHERE id='{sid_other}' AND user_id='{stranger[0]}'")=="1"
    a.sql(f"UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id='{stranger[0]}'")
    assert scalar(f"SELECT (banned_until>now())::text FROM auth.users WHERE id='{stranger[0]}'")=="true"
    negative_pair(other_token,"banned staff")
    a.sql(f"UPDATE auth.users SET banned_until=NULL WHERE id='{stranger[0]}'")
    other_token=login(stranger)
    sid_other=session(other_token)
    a.sql(f"UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE id='{sid_other}'")
    assert scalar(f"SELECT (not_after<now())::text FROM auth.sessions WHERE id='{sid_other}'")=="true"
    negative_pair(other_token,"expired staff session")
    a.sql(f"UPDATE auth.sessions SET not_after=NULL WHERE id='{sid_other}'")
    assert a.success(rpc(other_token,"my_role",{}),"restored synthetic session")=="staff"
    a.revoke_session_fixture(other_token)
    assert scalar(f"SELECT count(*) FROM auth.sessions WHERE id='{sid_other}'")=="0"
    negative_pair(other_token,"revoked staff session")
    revoked_token=other_token
    # Privileged DB AAL mismatch while the actual JWT is still AAL2.
    sid = session(aal2)
    a.sql(f"UPDATE auth.sessions SET aal='aal1' WHERE id='{sid}'")
    negative_pair(aal2,"admin JWT/database AAL mismatch")
    a.sql(f"UPDATE auth.sessions SET aal='aal2' WHERE id='{sid}'")
    # Valid staff default is retained (no MFA enrolled); staff cannot edit imported voucher.
    dayrow=positive(staff_token,"cashbook_write",book_payload(),"staff default add")
    assert float(dayrow["total_receipt"])==10
    version=dayrow["updated_at"]
    before=snapshot()
    refuse(staff_token,"cashbook_edit_imported",import_payload(),"staff imported correction")
    refuse(staff_token,"cashbook_write",book_payload(version,"delete",0),"staff delete")
    assert snapshot()==before
    other_token=login(stranger)
    before=snapshot()
    refuse(other_token,"cashbook_write",book_payload(version,"edit",0),"staff other owner's line")
    assert snapshot()==before
    dayrow=positive(staff_token,"cashbook_write",book_payload(version,"edit",0,12),"own line edit")
    assert float(dayrow["total_receipt"])==12
    dayrow=positive(staff_token,"cashbook_write",book_payload(dayrow["updated_at"],"cancel",0),"soft cancel")
    assert dayrow["lines"]["r"][0]["x"] is True and float(dayrow["total_receipt"])==0
    dayrow=positive(staff_token,"cashbook_write",book_payload(dayrow["updated_at"],"restore",0),"restore")
    assert not dayrow["lines"]["r"][0].get("x") and float(dayrow["total_receipt"])==12
    dayrow=positive(aal2,"cashbook_write",book_payload(dayrow["updated_at"]),"verified admin add")
    assert float(dayrow["total_receipt"])==22
    corrected=positive(aal2,"cashbook_edit_imported",import_payload(),"verified admin imported correction")
    import_version=corrected["updated_at"]
    assert float(corrected["a"])==11
    assert scalar(f"SELECT (ledger='Synthetic ledger' AND report_ledger='Synthetic ledger' AND amount=10 AND (cashbook_edit->>'a')::numeric=11)::text FROM public.cash_tally_vouchers WHERE date='{day}' AND ref='{ref}'")=="true"
    assert scalar("SELECT count(*) FROM public.audit_log WHERE tbl='cash_tally_vouchers' AND action='update' AND row_key LIKE '%COO-SEC-FIXTURE%'")=="1"
    print("PASS staff ownership, cancellation/restore totals, admin correction, immutable raw imported fields and audit",flush=True)
    # Staff enrollment enforces MFA for this valid identity. Keep authentic signed tokens.
    staff_aal2, factor=enroll(staff_token)
    negative_pair(staff_token,"staff prior AAL1 after factor enrollment",dayrow["updated_at"],import_version)
    dayrow=positive(staff_aal2,"cashbook_write",book_payload(dayrow["updated_at"]),"staff verified AAL2")
    assert float(dayrow["total_receipt"])==32
    before=snapshot()
    for token,label in [(staff_aal2,"staff"),(aal2,"admin")]:
        for table,field in [("cashbook_days",{"remarks":"forbidden direct write"}),
                            ("cash_tally_vouchers",{"amount":99})]:
            result=a.call("PATCH",f"/rest/v1/{table}?date=eq.{day}",field,token=token)
            assert result[0] in (401,403), f"direct DML {label}/{table}: HTTP {result[0]}"
            delete=a.call("DELETE",f"/rest/v1/{table}?date=eq.{day}",token=token)
            assert delete[0] in (401,403), f"direct DELETE {label}/{table}: HTTP {delete[0]}"
    assert snapshot()==before
    # RLS: live signed staff session can read own fixture; sales cannot read imported rows;
    # revoked existing JWT cannot expose imported rows (empty or explicit denial).
    assert len(a.success(a.call("GET",f"/rest/v1/cash_tally_vouchers?ref=eq.{ref}",token=aal2),"admin fixture read"))==1
    for token,label in [(sales_token,"sales"),(None,"anonymous"),(revoked_token,"revoked staff")]:
        result=a.call("GET",f"/rest/v1/cash_tally_vouchers?ref=eq.{ref}",token=token)
        assert result[0] in (401,403) or (result[0]==200 and result[1]==[]), label
    # Staff without an enrolled factor retain documented password access;
    # privileged factor removal is tested against the admin instead.
    ownerid=ident(claims(aal2)["sub"])
    a.sql(f"DELETE FROM auth.mfa_factors WHERE user_id='{ownerid}'")
    negative_pair(aal2,"admin verified factor removed",dayrow["updated_at"],import_version)
    a.revoke_session_fixture(aal2)
    negative_pair(aal2,"admin revoked JWT",dayrow["updated_at"],import_version)
    print("PASS Cashbook role/JWT/MFA/RLS/positive/negative acceptance; all denied calls left synthetic data unchanged",flush=True)

def main():
    seen=[]
    original=a.admin_mfa
    def capture():
        pair=original()
        seen.append(pair)
        return pair
    a.admin_mfa=capture
    release.main()
    assert len(seen)==1
    check_matrix(*seen[0])
    print("COO_SECURITY_RELEASE_ACCEPTANCE=PASS",flush=True)

if __name__=="__main__":
    main()
