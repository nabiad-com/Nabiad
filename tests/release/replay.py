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
# Managed Supabase projects may supply this event-trigger helper outside the
# application migration history. The disposable CLI image lacks it. Reconstruct
# fail-closed public-table RLS behavior only when the helper is absent.
# Do not replace an existing platform implementation or edit historical SQL.
sql('-c', """
DO $bootstrap$
BEGIN
 IF to_regprocedure('public.rls_auto_enable()') IS NULL THEN
  EXECUTE $definition$
   CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
   LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $body$
   DECLARE cmd record;
   BEGIN
    FOR cmd IN SELECT * FROM pg_event_trigger_ddl_commands()
    LOOP
     IF cmd.schema_name = 'public' AND cmd.object_type IN ('table','partitioned table')
        AND cmd.command_tag IN ('CREATE TABLE','CREATE TABLE AS','SELECT INTO') THEN
      EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', cmd.object_identity);
     END IF;
    END LOOP;
   END $body$
  $definition$;
  REVOKE ALL ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated;
  CREATE EVENT TRIGGER coo_fixture_rls_auto_enable ON ddl_command_end
   WHEN TAG IN ('CREATE TABLE','CREATE TABLE AS','SELECT INTO')
   EXECUTE FUNCTION public.rls_auto_enable();
 END IF;
END $bootstrap$;
""")
# Separate psql invocation: the probe rollback must not undo the bootstrap.
sql('-c', """
BEGIN;
CREATE TABLE public.coo_fixture_rls_probe(id integer);
DO $probe$ BEGIN
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.coo_fixture_rls_probe'::regclass) THEN
  RAISE EXCEPTION 'Automatic RLS fixture failed';
 END IF;
END $probe$;
ROLLBACK;
""")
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
