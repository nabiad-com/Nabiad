#!/usr/bin/env bash
# GitHub-hosted CI only; new network-disabled container, no published port, no external connection.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${GITHUB_REPOSITORY:-}" != nabiad-com/Nabiad || "${GITHUB_EVENT_NAME:-}" != pull_request ]]; then
  echo 'Refusing non-COO or non-PR CI execution' >&2
  exit 1
fi
umask 077
work="$(mktemp -d)"
container=""
cleanup() {
  if [[ -n "$container" ]]; then docker rm -fv "$container" >/dev/null || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
python3 tests/db/coo-admin-prepare-fixture.py "$work/migration.sql"
# No credentials from repository secrets or host environment are forwarded.
container="$(docker run --detach --network none --label coo-purpose=synthetic-admin-ci \
  --env POSTGRES_DB=coo_admin_fixture --env POSTGRES_USER=postgres \
  --env "POSTGRES_PASSWORD=$(python3 -c 'import secrets; print(secrets.token_hex(24))')" \
  postgres:16-bookworm)"
[[ "$(docker inspect --format '{{.HostConfig.NetworkMode}}' "$container")" == none ]]
[[ "$(docker inspect --format '{{index .Config.Labels "coo-purpose"}}' "$container")" == synthetic-admin-ci ]]
[[ "$(docker inspect --format '{{len .HostConfig.PortBindings}}' "$container")" == 0 ]]
psql_fixture() {
  docker exec -i "$container" psql -X -v ON_ERROR_STOP=1 --username=postgres --dbname=coo_admin_fixture "$@"
}
ready=0
for attempt in $(seq 1 60); do
  # Wait until final postmaster PID 1 (not the entrypoint bootstrap server).
  if docker exec "$container" sh -c 'test "$(cat /proc/1/comm)" = postgres && pg_isready -U postgres -d coo_admin_fixture' >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[[ "$ready" == 1 ]]
psql_fixture -Atc "SELECT current_database(), current_setting('server_version'), inet_server_addr() IS NULL;"
[[ "$(psql_fixture -Atc 'SELECT current_database()')" == coo_admin_fixture ]]
[[ "$(psql_fixture -Atc 'SELECT inet_server_addr() IS NULL')" == t ]]
docker inspect --format 'Fixture image: {{.Image}}; network: {{.HostConfig.NetworkMode}}' "$container"
run_sql() {
  local file="$1" label="$2" err
  if ! psql_fixture < "$file" 2>&1 | tee "$work/current.log"; then
    err="$(grep -m1 -E 'ERROR:|FATAL:' "$work/current.log" || true)"
    printf '::error title=%s::%s\n' "$label" "${err:-PostgreSQL execution failed}"
    return 1
  fi
}
run_sql tests/db/coo-admin-fixture.sql fixture
# Verify wrong identity fails with no partial migration. Never print candidate SQL.
psql_fixture -qc "UPDATE public.profiles SET active=false WHERE email='owner@example.test';"
if psql_fixture < "$work/migration.sql" > "$work/wrong-target.log" 2>&1; then
  echo 'Wrong-target migration unexpectedly succeeded' >&2; exit 1
fi
grep -q 'COO identity or dependency mismatch' "$work/wrong-target.log"
[[ "$(psql_fixture -Atc "SELECT to_regprocedure('public.coo_admin_verified()') IS NULL")" == t ]]
echo 'PASS wrong-target preflight rollback'
psql_fixture -qc "UPDATE public.profiles SET active=true WHERE email='owner@example.test';"
run_sql "$work/migration.sql" migration
run_sql tests/db/coo-admin-acceptance.sql acceptance
echo 'Synthetic-only PostgreSQL execution complete; no GoTrue, production, Tally or deployment.'
