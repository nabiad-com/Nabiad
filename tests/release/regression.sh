#!/usr/bin/env bash
# Run existing suites against a temporary copy; never change production/demo config.
set -uo pipefail
mkdir -p "$REL_ARTIFACTS" "$RUNNER_TEMP/rel-regression"
cp -a . "$RUNNER_TEMP/rel-regression/"
cd "$RUNNER_TEMP/rel-regression"
# Existing fixture-only harnesses predate COO's fail-closed config. Make their
# intended synthetic DEMO/Mock mode explicit in test fixtures only.
python3 - <<'PY'
from pathlib import Path
p=Path('tests/ui/ui-smoke-test.js')
p.write_text(p.read_text().replace('SUPABASE_URL: "", SUPABASE_ANON_KEY:', 'ALLOW_DEMO: true, SUPABASE_URL: "", SUPABASE_ANON_KEY:'))
for p in Path('tests/ui').glob('*-test.js'):
    contents=p.read_text()
    if 'https://mock.invalid' in contents:
        p.write_text(contents.replace('https://mock.invalid','https://mock-test.supabase.co').replace('SUPABASE_ANON_KEY: "mock"','SUPABASE_ANON_KEY: "mock-synthetic-test-key-long-enough"'))
PY
export NODE_OPTIONS="--require=$PWD/tests/release/isolated-browser.cjs"
failure=0
for t in tests/unit/*-test.js tests/ui/*-test.js; do
  name="$(basename "$t" .js)"
  echo "RUN $t"
  args=()
  if [[ "$name" == "ui-smoke-test" ]]; then args=(--jobs 4); fi
  if [[ "$name" == "ui-audit-test" ]]; then args=(--report); fi
  if timeout 300 node "$t" "${args[@]}" >"$REL_ARTIFACTS/$name.log" 2>&1; then
    echo "PASS $t"; tail -n 3 "$REL_ARTIFACTS/$name.log"
  else echo "FAIL $t"; tail -n 12 "$REL_ARTIFACTS/$name.log"; failure=1; fi
done
echo "NOT RUN (legacy exploratory report, private dev fixtures not permitted): tests/ui/tally-dashboard-ui-test.py"
exit "$failure"
