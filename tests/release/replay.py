"""Disposable reconstruction only. No historical migration is modified."""
import json, os, pathlib, re, subprocess
db=os.environ['DB_URL']
assert re.fullmatch(r'postgresql://postgres:[^@]+@(127\.0\.0\.1|localhost):54322/postgres',db)
def sql(*args):
    subprocess.run(['psql',db,'-X','-v','ON_ERROR_STOP=1','-q',*args],check=True)
# The local managed-style postgres role cannot ALTER SYSTEM. All repository
# schedules are local SQL only; remove any local jobs before and after each file.
# No remote endpoint or credential is available to the stack.
sql('-c',"DO $$ BEGIN IF to_regclass('cron.job') IS NOT NULL THEN PERFORM cron.unschedule(jobid) FROM cron.job; END IF; END $$")
files=sorted(json.load(open('database/migration-manifest.json'))['migrations'],key=lambda m:m['order'])
for item in files:
    if item['status']=='conditional':
        print(f"SKIP conditional {item['file']} (not part of recorded applied baseline)",flush=True)
        continue
    print(f"REPLAY {item['order']:02} {item['file']}",flush=True)
    sql('-f',str(pathlib.Path('database/migrations')/item['file']))
    # Jobs from historic schema are not part of acceptance.
    sql('-c',"DO $$ BEGIN IF to_regclass('cron.job') IS NOT NULL THEN PERFORM cron.unschedule(jobid) FROM cron.job; END IF; END $$")
print('Full recorded/non-conditional history reconstructed in disposable database',flush=True)
