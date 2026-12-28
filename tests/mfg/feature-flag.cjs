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
