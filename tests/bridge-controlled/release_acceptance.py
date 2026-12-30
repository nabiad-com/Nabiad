"""Production schema reconciliation; disposable hosted runner only.
Runs the original controlled acceptance against the current combined Auth/Admin/MFG
schema, not the earlier reconstruction without the Auth role proposal.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import acceptance as a

def main():
    # Importing acceptance enforces exact loopback endpoints and GITHUB_ACTIONS.
    seed=json.loads((Path(os.environ["RUNNER_TEMP"])/"bridge-seed.json").read_text())
    source=(a.ROOT/"database/coo_auth_route_guard.sql").read_text()
    anchors=list(dict.fromkeys(re.findall(r"'([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})'",source)))
    assert len(anchors)==8 and len(seed["ids"])==8
    for old,new in zip(anchors,seed["ids"]):
        assert re.fullmatch(r"[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}",new)
        source=source.replace(old,new)
    source=source.replace("coo@nabiad.com","owner@example.test")
    aal1,aal2=a.admin_mfa()
    with tempfile.TemporaryDirectory() as tmp:
        candidate=Path(tmp)/"route.sql"
        candidate.write_text(source)
        subprocess.run(["psql",os.environ["DB_URL"],"-X","-q","-v","ON_ERROR_STOP=1","-f",str(candidate)],check=True)
    # Exact role definition hash was observed in the live COO catalog; no
    # production endpoint or data is used in this hosted acceptance.
    a.sql("DO $$ BEGIN IF md5(pg_get_functiondef(to_regprocedure('public.my_role()'))) <> '987d1c53959f93f1495f46f00931155e' THEN RAISE EXCEPTION 'Role definition differs from verified COO catalog'; END IF; END $$;")
    print("PASS combined production Auth role definition matches observed catalog",flush=True)
    # Exact rollback test before a live operator or any new records. First
    # exercise partial migration, then complete zero-row schema and rollback.
    def migrate(name, check=True):
        result=subprocess.run(["psql",os.environ["DB_URL"],"-X","-q","-v","ON_ERROR_STOP=1","-f",str(a.ROOT/"database"/name)],capture_output=True,text=True)
        if check and result.returncode:
            print("SYNTHETIC_MIGRATION_FAILURE",name,flush=True)
            for line in result.stderr.splitlines():
                if "ERROR:" in line or "DETAIL:" in line or "HINT:" in line:
                    print(line[:300],flush=True)
            raise AssertionError("isolated migration failed")
        return result
    def catalog():
        q="""SELECT md5(pg_get_functiondef(to_regprocedure('public.is_tally_bridge()'))) ||
        '|' || (SELECT string_agg(format('%s:%s:%s:%s',grantor,grantee,privilege_type,is_grantable),',' ORDER BY grantor,grantee,privilege_type,is_grantable) FROM pg_proc CROSS JOIN LATERAL aclexplode(proacl) WHERE oid=to_regprocedure('public.is_tally_bridge()')) ||
        '|' || (SELECT s FROM pg_roles r CROSS JOIN LATERAL unnest(r.rolconfig) s WHERE r.rolname='authenticator' AND s LIKE 'pgrst.db_pre_request=%') ||
        '|' || (SELECT count(*)::text FROM pg_policies WHERE schemaname='public' AND tablename IN ('tally_ledgers','tally_vouchers','tally_sync_runs','tally_groups','tally_stock')) ||
        '|' || (SELECT count(*)::text FROM pg_indexes WHERE schemaname='public' AND tablename='tally_vouchers')"""
        return subprocess.check_output(["psql",os.environ["DB_URL"],"-X","-At","-v","ON_ERROR_STOP=1","-c",q],text=True).strip()
    baseline=catalog()
    rollback="coo_bridge_locked_release_rollback.sql"
    for complete in (False,True):
        migrate("coo_bridge_security_candidate.sql")
        if complete: migrate("coo_controlled_backfill_candidate.sql")
        migrate(rollback)
        restored=catalog()
        if restored!=baseline:
            labels=("function_definition_md5","effective_acl","pre_request","policy_count","index_count")
            for field, before, after in zip(labels,baseline.split("|"),restored.split("|")):
                if before!=after:
                    print("SYNTHETIC_ROLLBACK_DIFFERENCE",field,"before="+before,"after="+after,flush=True)
            raise AssertionError("rollback catalog mismatch")
        a.sql("DO $$ BEGIN IF to_regnamespace('coo_bridge_private') IS NOT NULL OR to_regclass('public.coo_backfill_receipts') IS NOT NULL THEN RAISE EXCEPTION 'Rollback left candidate schema'; END IF; END $$;")
        print("PASS exact catalog restored after "+("full locked release" if complete else "partial first migration"),flush=True)
    a.admin_mfa=lambda:(aal1,aal2)
    a.run()
    assert a.success(a.post_rpc(aal2,"my_role",{}),"owner role after bridge migration")=="admin"
    a.denied(a.post_rpc(aal1,"coo_mfg_snapshot",{}),"privileged AAL1 manufacturing access")
    assert a.success(a.post_rpc(aal2,"coo_mfg_snapshot",{}),"AAL2 manufacturing access")["can_write"] is True
    reject=migrate(rollback,check=False)
    assert reject.returncode!=0 and "Rollback refused" in reject.stderr
    a.sql("DO $$ BEGIN IF (SELECT count(*) FROM public.coo_backfill_receipts)<>839 THEN RAISE EXCEPTION 'Rollback changed accepted receipts'; END IF; END $$;")
    print("PASS rollback refuses registered operators and accepted data",flush=True)
    print("PASS existing protected Auth/Admin/Manufacturing access remains compatible",flush=True)

if __name__=="__main__":main()
