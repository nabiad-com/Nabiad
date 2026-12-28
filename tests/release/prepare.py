"""Re-key candidate anchors only, preserving the production proposal unchanged."""
import json, os, re, subprocess, pathlib
db=os.environ['DB_URL']
assert re.fullmatch(r'postgresql://postgres:[^@]+@(127\.0\.0\.1|localhost):54322/postgres',db)
seed=json.loads(pathlib.Path(os.environ['REL_SEED']).read_text())
ids=seed['ids']
assert len(set(ids))==8 and all(re.fullmatch(r'[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}',i) for i in ids)
source=pathlib.Path('database/coo_admin_rpc_hardening.sql').read_text()
anchors=list(dict.fromkeys(v for v in re.findall(r"'([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})'",source) if v!='00000000-0000-0000-0000-000000000000'))
assert len(anchors)==8 and source.count("'coo@nabiad.com'")==1
for old,new in zip(anchors,ids): source=source.replace(old,new)
source=source.replace("'coo@nabiad.com'","'owner@example.test'")
assert not any(old in source for old in anchors)
pathlib.Path(os.environ['REL_PROPOSAL']).write_text(source)
catalog=pathlib.Path('tests/release/coo-catalog-readonly.sql').read_text()
for old,new in zip(anchors,ids): catalog=catalog.replace(old,new)
catalog=catalog.replace("'coo@nabiad.com'","'owner@example.test'")
pathlib.Path(os.environ['REL_PROPOSAL']+'.catalog.sql').write_text(catalog)
def sql(stmt,check=True):
    return subprocess.run(['psql',db,'-X','-q','-v','ON_ERROR_STOP=1','-c',stmt],check=check)
sql("UPDATE public.profiles SET role='staff',active=false WHERE id IN ("+','.join("'"+i+"'" for i in ids)+")")
# Wrong-target check: owner still inactive must fail and candidate transaction roll back.
r=subprocess.run(['psql',db,'-X','-q','-v','ON_ERROR_STOP=1','-f',os.environ['REL_PROPOSAL']],capture_output=True,text=True)
assert r.returncode!=0 and 'COO identity or dependency mismatch' in r.stderr, r.stderr[:700]
print('PASS wrong-target transaction aborts',flush=True)
sql(f"UPDATE public.profiles SET role='admin', active=true WHERE id='{ids[0]}'")
