const assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs');
const source=fs.readFileSync('src/manufacturing.js','utf8');
for(const [DEMO,CFG] of [[false,{}],[false,{MANUFACTURING_ENABLED:false}],[true,{MANUFACTURING_ENABLED:true}]]){
  const ROUTES={existing:{title:'existing'}},original=JSON.stringify(ROUTES);
  const ctx={DEMO,CFG,ROUTES};
  vm.runInNewContext(source,ctx);
  assert.equal(JSON.stringify(ROUTES),original);
}
assert.ok(!source.includes('localStorage')&&!source.includes('sessionStorage'));
console.log('PASS: feature disabled leaves native routes unmodified; Demo isolated; manufacturing no persistent client storage');

// Real allowlisted build with synthetic key. No network, secrets or deployment.
const os=require('node:os'),path=require('node:path'),cp=require('node:child_process');
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'coo-build-flag-'));
try {
  for(const [branch,flag,expected] of [['main',undefined,true],['main','false',false],['preview',undefined,false],['preview','true',false]]){
    const out=path.join(tmp,'out');
    const env={...process.env,CF_PAGES:'1',CF_PAGES_BRANCH:branch,CF_PAGES_COMMIT_SHA:'0123456789abcdef0123456789abcdef01234567',COO_SUPABASE_PUBLISHABLE_KEY:'sb_publishable_ISOLATED_TEST_ONLY'};
    delete env.COO_MANUFACTURING_ENABLED;if(flag!==undefined)env.COO_MANUFACTURING_ENABLED=flag;
    cp.execFileSync('bash',['scripts/build-pages.sh',out],{env,stdio:'pipe'});
    const box={window:{}};vm.runInNewContext(fs.readFileSync(path.join(out,'config.js'),'utf8'),box);
    assert.equal(box.window.NABIAD_CONFIG.MANUFACTURING_ENABLED,expected);
    assert.equal(box.window.NABIAD_CONFIG.ALLOW_DEMO,false);
    assert.ok(box.window.NABIAD_CONFIG.SUPABASE_URL.endsWith('.supabase.co'));
    assert.equal(box.window.NABIAD_CONFIG.SUPABASE_ANON_KEY,'sb_publishable_ISOLATED_TEST_ONLY');
    assert.ok(!fs.existsSync(path.join(out,'database')));
  }
  console.log('PASS: production-only enablement, explicit kill switch, preview disabled, allowlisted build');
} finally {fs.rmSync(tmp,{recursive:true,force:true});}
