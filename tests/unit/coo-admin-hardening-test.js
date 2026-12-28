// Offline-only regression checks. No credentials, network calls or live JWTs.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const root = path.resolve(__dirname, "../..");
const app = fs.readFileSync(path.join(root, "src/app.js"), "utf8");
const audit = fs.readFileSync(path.join(root, "src/audit.js"), "utf8");
const sql = fs.readFileSync(path.join(root, "database/coo_admin_rpc_hardening.sql"), "utf8");
function method(source, name) {
  const line = source.split("\n").find(l => l.trim().startsWith("async " + name + "("));
  assert.ok(line, name);
  return line.trim().replace(/,$/, "");
}
async function run() {
  let count = 0;
  function check(name, fn) { return Promise.resolve().then(fn).then(() => { count++; console.log("PASS " + name); }); }
  const state = { result: {}, hit: 0 };
  const sb = {
    from(t) { assert.equal(t, "profiles"); state.hit++; return this; },
    update() { return this; },
    eq(k) { assert.equal(k, "id"); return this; },
    select(k) { assert.equal(k, "id"); return Promise.resolve(state.result); },
    rpc() { state.hit++; return Promise.resolve(state.result); }
  };
  const sandbox = { sb, VA: null, cooAssertManageable(id) { if (id === "locked") throw new Error("locked"); }, userErr: e => e, writeDenied: () => new Error("denied") };
  const api = vm.runInNewContext("({" + method(app, "updateProfile") + "," + method(audit, "viewAsScope") + "," + method(audit, "deleteUser") + "})", sandbox);
  await check("profile update confirms exact target", async () => { state.result = { data: [{ id: "fixture" }] }; await api.updateProfile("fixture", {}); });
  await check("RLS zero rows is not success", async () => { state.result = { data: [] }; await assert.rejects(api.updateProfile("fixture", {}), /denied/); });
  await check("different row is not success", async () => { state.result = { data: [{ id: "other" }] }; await assert.rejects(api.updateProfile("fixture", {}), /denied/); });
  await check("multiple rows are not success", async () => { state.result = { data: [{ id: "fixture" }, { id: "other" }] }; await assert.rejects(api.updateProfile("fixture", {}), /denied/); });
  await check("profile error propagates", async () => { state.result = { error: new Error("db error") }; await assert.rejects(api.updateProfile("fixture", {}), /db error/); });
  await check("locked profile rejected before network", async () => { const hits = state.hit; await assert.rejects(api.updateProfile("locked", {}), /locked/); assert.equal(state.hit, hits); });
  await check("locked delete rejected before network", async () => { const hits = state.hit; await assert.rejects(api.deleteUser("locked"), /locked/); assert.equal(state.hit, hits); });
  await check("missing scope RPC fails closed", async () => { state.result = { error: new Error("PGRST202") }; await assert.rejects(api.viewAsScope("fixture"), /PGRST202/); });
  await check("null scope rejected", async () => { state.result = { data: null }; await assert.rejects(api.viewAsScope("fixture"), /Invalid admin scope/); });
  await check("legitimate unscoped response", async () => { state.result = { data: { scoped: false } }; assert.equal((await api.viewAsScope("fixture")).scoped, false); });
  await check("legitimate scoped response", async () => { state.result = { data: { scoped: true, party_ids: [] } }; assert.equal((await api.viewAsScope("fixture")).scoped, true); });
  await check("SQL lexical dollar delimiters balanced", () => {
    const tokens = [...sql.matchAll(/\$[a-zA-Z_][a-zA-Z_0-9]*\$|\$\$/g)].map(x => x[0]);
    assert.equal(tokens.length % 2, 0);
    for (let i = 0; i < tokens.length; i += 2) assert.equal(tokens[i], tokens[i+1]);
    assert.doesNotMatch(sql, /\bas \$\s|\bend \$;/i);
  });
  await check("all sixteen admin RPCs explicitly call common guard and restrict execution", () => {
    const chunks = [...sql.matchAll(/create or replace function public\.(admin_\w+)\([^]*?(?=create or replace function|-- Verify grants before commit)/gi)];
    assert.equal(chunks.length, 16);
    for (const [body, name] of chunks) {
      assert.match(body, /PERFORM public\.coo_admin_verified\(\)/i, name);
      assert.match(body, /search_path (?:TO|=) ''/i, name);
      assert.match(body, /REVOKE EXECUTE ON FUNCTION[^;]+FROM PUBLIC, anon/i, name);
      assert.match(body, /GRANT EXECUTE ON FUNCTION[^;]+TO authenticated/i, name);
    }
  });
  await check("identity gate, protected accounts, direct writes and bounded grant check present", () => {
    assert.match(sql, /COO identity or dependency mismatch/);
    assert.match(sql, /s\.user_id = auth\.uid\(\)/);
    assert.match(sql, /s\.aal::text = 'aal2'/);
    assert.match(sql, /coo_profile_guard BEFORE UPDATE OR DELETE/);
    assert.match(sql, /REVOKE INSERT, DELETE ON public\.profiles/);
    assert.match(sql, /REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public\.sales_group_access/);
    assert.match(sql, /REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public\.audit_log/);
    assert.match(sql, /checked <> 16/);
    assert.match(sql, /BEGIN;[\s\S]*COMMIT;\s*$/);
  });
  console.log(count + " offline checks passed; SQL execution and live Auth/RLS are NOT tested.");
}
run().catch(e => { console.error(e); process.exitCode = 1; });
