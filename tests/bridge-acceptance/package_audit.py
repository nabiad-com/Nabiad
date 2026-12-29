"""Static packaging safety evidence for exact owner branch; no app/installer execution."""
import hashlib,json,pathlib,re,subprocess,sys
p=pathlib.Path(sys.argv[1])
cfg=json.loads((p/'config.example.json').read_text(encoding="utf-8"))
assert cfg['tally_url']=='http://127.0.0.1:19000'
assert cfg['supabase_url']=='https://qllipgerovlypjokfvpx.supabase.co'
assert cfg['companies']==[] and cfg['supabase_anon_key']=='PUBLISHABLE-KEY-ONLY'
assert all(cfg[k] is False for k in ('distribution_posting_enabled','cashbank_posting_enabled','party_ledger_create_enabled'))
iss=(p/'packaging/NabiadDataBridge.iss').read_text(encoding="utf-8")
assert 'DefaultDirName={localappdata}\\Programs\\NABIAD COO DATA BRIDGE' in iss
assert 'PrivilegesRequired=lowest' in iss and 'NabiadCOOBridgeNightly' in iss
assert 'TASK_NAME = "NabiadCOOBridgeNightly"' in (p/'nightly_sync.py').read_text(encoding="utf-8")
assert 'self.ui.get("auto_update", False)' in (p/'nabiad_bridge_app.pyw').read_text(encoding="utf-8")
print('PASS separate default directory/task, no company/credentials, posting and automatic update off')
m=json.loads((p/'update_manifest.json').read_text(encoding="utf-8"))
mismatch=[name for name,sha in m['files'].items() if hashlib.sha256(subprocess.check_output(["git","-C",str(p),"show","HEAD:tools/tally-bridge/"+name])).hexdigest()!=sha]
if 'coo_boundary.py' not in m['files']: mismatch.append('coo_boundary.py (missing)')
print('MANIFEST_MISMATCH=',','.join(mismatch) or 'none')
print('RELEASE_GATE=BLOCKED: no authorized private updater release channel, exact build only')
