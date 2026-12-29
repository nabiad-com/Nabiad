/* Actual app sources + actual GoTrue; only local hosting/config compatibility adapter. */
const {chromium}=require('playwright'), assert=require('node:assert/strict'), http=require('node:http'), fs=require('node:fs'), path=require('node:path');
const root=path.resolve(__dirname,'../..'), out=process.env.REL_ARTIFACTS;
const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.json':'application/json','.svg':'image/svg+xml','.png':'image/png','.woff2':'font/woff2','.wasm':'application/wasm','.ico':'image/x-icon'};
async function run({url,key,seed,secret,freshCode,pass}){
 const srv=http.createServer((req,res)=>{
  const u=new URL(req.url,'http://127.0.0.1').pathname;
  if(u==='/config.js'){res.setHeader('Content-Type','application/javascript');return res.end('window.NABIAD_CONFIG='+JSON.stringify({SUPABASE_URL:url,SUPABASE_ANON_KEY:key,ALLOW_DEMO:false,MANUFACTURING_ENABLED:true,START_DATE:'2026-11-14',PENDING_ALERT_DAYS:3,CLOSING_REMIND_HOUR:17,SKIP_FRIDAY:true}));}
  const f=path.resolve(root,'.'+(u==='/'?'/index.html':u));
  if(!f.startsWith(root+'/')||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end();}
  res.setHeader('Content-Type',mime[path.extname(f)]||'application/octet-stream');
  if(u==='/'||u==='/index.html')return res.end(fs.readFileSync(f,'utf8').replace("connect-src 'self'","connect-src 'self' http://127.0.0.1:54321"));
  if(u==='/src/app.js'){
   const s=fs.readFileSync(f,'utf8');
   // Only admit this disposable loopback URL; no alteration to auth, MFA, application state or route code.
   const lines=s.split('\n'); const i=lines.findIndex(l=>l.startsWith('const BACKEND_CONFIGURED = '));assert.ok(i>=0);
   lines[i]=lines[i].replace("const BACKEND_CONFIGURED = ","const BACKEND_CONFIGURED = CFG.SUPABASE_URL === 'http://127.0.0.1:54321' || ");
   return res.end(lines.join('\n'));
  }
  return fs.createReadStream(f).pipe(res);
 });
 await new Promise(r=>srv.listen(0,'127.0.0.1',r));
 const base='http://127.0.0.1:'+srv.address().port, browser=await chromium.launch();
 try{
  for(const width of [1366,390]){
   const ctx=await browser.newContext({viewport:{width,height:900},serviceWorkers:'block'});
   await ctx.route('**/*',r=>{const u=new URL(r.request().url());return u.hostname==='127.0.0.1'||u.hostname==='localhost'||u.protocol==='data:'?r.continue():r.abort()});
   await ctx.addInitScript(()=>{localStorage.setItem('nabiad_lang','en');localStorage.setItem('nabiad_theme','light')});
   const page=await ctx.newPage(), errs=[];
   page.on('pageerror',e=>errs.push(e.message));page.on('dialog',d=>d.dismiss());
   try{
    await page.goto(base);await page.locator('#em').fill(seed.email);await page.locator('#pw').fill(seed.password);await page.locator('#lb').click();
    await page.locator('#mf-c').waitFor({timeout:30000});
    await page.screenshot({path:path.join(out,'real-mfa-'+width+'.png')}); // Nothing entered; no secret visible.
    await page.locator('#mf-c').fill(await freshCode(secret));
    await page.locator('.shell').waitFor({timeout:60000});
    await page.waitForTimeout(3000);await page.keyboard.press('Escape');pass('real login + MFA UI '+width+'px');
    const available=await page.evaluate(()=>allowed());assert.ok(available.includes('admin')&&available.includes('dash'));
    const wanted=['dash','accounts','cheques','closing','reports','cash','cashsum','dcol','drep','admin',...available.filter(x=>x.startsWith('mfg'))];
    const routes=[...new Set(wanted)].filter(k=>available.includes(k));
    for(const k of routes){
     await page.evaluate(k=>location.hash='#/'+k,k);
     await page.waitForTimeout(1400);await page.keyboard.press('Escape');await page.locator('#view').waitFor();
     const overflow=await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth);
     assert.ok(overflow<=2,'page horizontal overflow '+k+' '+width+'px '+overflow);
     assert.ok(!errs.length,'JS error at '+k+': '+errs.join('; '));
     if(['dash','accounts','cheques','admin','mfg'].includes(k)||k==='mfgdash'||k==='mfg_dash')await page.screenshot({path:path.join(out,'real-'+width+'-'+k+'.png')});
    }
    pass('real responsive routes '+width+'px: '+routes.join(', '));
    await page.evaluate(()=>location.hash='#/admin?tab=usr');await page.waitForTimeout(2000);
    await page.screenshot({path:path.join(out,'real-admin-users-'+width+'.png')});
    assert.ok(!errs.length,errs.join('; '));pass('real Admin user-management screen '+width+'px');
   }catch(e){await page.screenshot({path:path.join(out,'failure-'+width+'.png')}).catch(()=>{});throw e}
   finally{await ctx.close()}
  }
 }finally{await browser.close();srv.close()}
}
module.exports={run};
