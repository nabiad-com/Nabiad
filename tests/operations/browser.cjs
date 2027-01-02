/* Native source, test-only synthetic authentication and snapshot adapter. No production. */
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');
const {chromium}=require('playwright');const fixture=require('./aging.cjs');
const root=process.env.COO_BROWSER_ROOT,out=process.env.COO_BROWSER_ARTIFACTS;
const snapshot={revision:1,can_write:false,can_manage_access:false,data:{
factories:[{id:'F1',name:'Synthetic Factory',status:'Active'}],
lines:[{id:'L1',name:'Coil',factory:'F1',product:'Mosquito Coil'},{id:'L2',name:'Powder',factory:'F1',product:'Washing Powder'}],
warehouses:[],materials:[],boms:[{id:'B1',line:'L1',uom:'pcs'},{id:'B2',line:'L2',uom:'packs'}],
orders:[{id:'O1',bom:'B1',date:'2026-12-29',actual:100,status:'Completed'},{id:'O2',bom:'B2',date:'2027-01-01',actual:50,status:'Completed'}],consumption:[],wastage:[],costing:[{id:'O1',material:'100.00',waste:'0.00',labor:'20.00',overhead:'5.00',total:'125.00',unit:'1.25'},{id:'O2',material:'200.00',waste:'0.00',labor:'20.00',overhead:'5.00',total:'225.00',unit:'4.50'}]}};
(async()=>{
assert.ok(root&&out);fs.mkdirSync(out,{recursive:true});
const app=path.join(root,'src/app.js'),boot='if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot, { once: true });\nelse boot();';
let src=fs.readFileSync(app,'utf8');assert.ok(src.includes(boot));
const adapter=async function(){startI18n();PERF.off=true;const uid='synthetic-ci';S.me={id:uid,email:'ci@example.invalid',name:'Synthetic CI',role:window.__ROLE,active:true};S.loaded=true;sb={auth:{getSession:async()=>({data:{session:{user:{id:uid}}}})},rpc:async n=>n==='coo_mfg_snapshot'?{data:window.__SNAP}:{error:{code:'42501',message:'Synthetic-only fixture'}}};Outbox.flush=async()=>{};shell();await route();};
fs.writeFileSync(app,src.replace(boot,'document.addEventListener("DOMContentLoaded", '+adapter.toString()+', {once:true});'));
fs.writeFileSync(path.join(root,'config.js'),'window.NABIAD_CONFIG='+JSON.stringify({ALLOW_DEMO:false,MANUFACTURING_ENABLED:true,SUPABASE_URL:'http://127.0.0.1:54321',SUPABASE_ANON_KEY:'synthetic-only',START_DATE:'2026-01-01',PENDING_ALERT_DAYS:3,CLOSING_REMIND_HOUR:17,SKIP_FRIDAY:true})+';');
const mime={'.js':'application/javascript','.html':'text/html','.css':'text/css','.svg':'image/svg+xml','.png':'image/png','.json':'application/json'};
const server=http.createServer((req,res)=>{const f=path.resolve(root,'.'+(req.url==='/'?'/index.html':new URL(req.url,'http://127.0.0.1').pathname));if(!f.startsWith(path.resolve(root)+path.sep)){res.writeHead(403);return res.end();}fs.readFile(f,(e,d)=>{if(e){res.writeHead(404);return res.end();}res.writeHead(200,{'Content-Type':mime[path.extname(f)]||'application/octet-stream','Cache-Control':'no-store'});res.end(d);});});
await new Promise(r=>server.listen(0,'127.0.0.1',r));let browser;
try{browser=await chromium.launch({headless:true});const origin='http://127.0.0.1:'+server.address().port;
for(const [role,width] of [['admin',1440],['admin',390],['staff',1440]]){
const ctx=await browser.newContext({viewport:{width,height:900},serviceWorkers:'block'});
await ctx.route('**/*',r=>new URL(r.request().url()).origin===origin?r.continue():r.abort());
await ctx.addInitScript(({role,snapshot})=>{window.__ROLE=role;window.__SNAP=snapshot;localStorage.setItem('nabiad_lang','en');},{role,snapshot});
const p=await ctx.newPage(),errors=[];p.on('pageerror',e=>errors.push(e.message));
await p.goto(origin+'/#/receivableaging');
if(role==='staff'){await p.locator('#view').waitFor();assert.equal(await p.locator('[data-k=receivableaging]').count(),0);assert.equal(await p.locator('#ra-file').count(),0);console.log('PASS non-admin route denied');await ctx.close();continue;}
await p.locator('#ra-file').waitFor();assert.match(await p.locator('#ra-info').innerText(),/unavailable/);
await p.locator('#ra-company').fill(fixture.company);
await p.locator('#ra-file').setInputFiles({name:'synthetic.json',mimeType:'application/json',buffer:Buffer.from(JSON.stringify(fixture))});
await p.locator('#ra-net').waitFor();assert.match(await p.locator('#ra-net').innerText(),/95\.00/);
await p.screenshot({path:path.join(out,'aging-'+width+'.png'),fullPage:true});
await p.locator('#ra-party').selectOption('A');assert.match(await p.locator('#ra-net').innerText(),/45\.00/);
await p.locator('#ra-clear').click();assert.equal(await p.locator('#ra-net').count(),0);
await p.evaluate(()=>location.hash='#/mfgcost');await p.locator('#mf-cost-line').waitFor();
assert.match(await p.locator('#mf-cost-total').innerText(),/350/);
await p.locator('#mf-cost-line').selectOption('L2');assert.match(await p.locator('#mf-cost-total').innerText(),/225/);
await p.screenshot({path:path.join(out,'costing-'+width+'.png'),fullPage:true});
await p.locator('#mf-cost-from').fill('2027-02-01');await p.locator('#mf-cost-to').fill('2027-01-01');assert.match(await p.locator('#mf-cost-error').innerText(),/valid date range/);
await p.evaluate(()=>location.hash='#/receivableaging');await p.locator('#ra-file').waitFor();assert.match(await p.locator('#ra-info').innerText(),/unavailable/);
assert.deepEqual(errors,[]);console.log('PASS native aging and costing UI '+width+'px, route cleanup');await ctx.close();
}
}finally{if(browser)await browser.close();await new Promise(r=>server.close(r));}
})().catch(e=>{console.error(e);process.exitCode=1;});
