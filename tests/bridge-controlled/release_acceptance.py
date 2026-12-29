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
    a.admin_mfa=lambda:(aal1,aal2)
    a.run()
    assert a.success(a.post_rpc(aal2,"my_role",{}),"owner role after bridge migration")=="admin"
    a.denied(a.post_rpc(aal1,"coo_mfg_snapshot",{}),"privileged AAL1 manufacturing access")
    assert a.success(a.post_rpc(aal2,"coo_mfg_snapshot",{}),"AAL2 manufacturing access")["can_write"] is True
    print("PASS existing protected Auth/Admin/Manufacturing access remains compatible",flush=True)

if __name__=="__main__":main()
