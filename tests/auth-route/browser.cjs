/* Actual existing application, genuine local Supabase login, no auth/route mock. */
const {chromium}=require('playwright'),assert=require('node:assert/strict'),http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const root=path.resolve(__dirname,'../..'),out=process.env.REL_ARTIFACTS;
const mime={'.html':'text/html','.js':'application/javascript','.css':'text/css','.json':'application/json','.svg':'image/svg+xml','.png':'image/png','.woff2':'font/woff2','.wasm':'application/wasm','.ico':'image/x-icon'};
async function run({url,key,seed,secret,freshCode,staff,pass}){
 const srv=http.createServer((req,res)=>{
  const u=new URL(req.url,'http://127.0.0.1').pathname;
  if(u==='/config.js'){res.setHeader('Content-Type','application/javascript');return res.end('window.NABIAD_CONFIG='+JSON.stringify({SUPABASE_URL:url,SUPABASE_ANON_KEY:key,ALLOW_DEMO:false,MANUFACTURING_ENABLED:true,START_DATE:'2026-11-14',PENDING_ALERT_DAYS:3,CLOSING_REMIND_HOUR:17,SKIP_FRIDAY:true}));}
  const f=path.resolve(root,'.'+(u==='/'?'/index.html':u));if(!f.startsWith(root+'/')||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);return res.end();}
  res.setHeader('Content-Type',mime[path.extname(f)]||'application/octet-stream');
  if(u==='/'||u==='/index.html')return res.end(fs.readFileSync(f,'utf8').replace("connect-src 'self'","connect-src 'self' http://127.0.0.1:54321"));
  if(u==='/src/app.js')return res.end(fs.readFileSync(f,'utf8').replace('const BACKEND_CONFIGURED = ','const BACKEND_CONFIGURED = CFG.SUPABASE_URL === "http://127.0.0.1:54321" || '));
  fs.createReadStream(f).pipe(res);
 });
 await new Promise(r=>srv.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+srv.address().port,browser=await chromium.launch();
 try{
  for(const [width,user,admin] of [[1366,seed,true],[390,seed,true],[1366,staff,false],[390,staff,false]]){
   const ctx=await browser.newContext({viewport:{width,height:900},serviceWorkers:'block'});
   await ctx.route('**/*',r=>{const u=new URL(r.request().url());return ['127.0.0.1','localhost'].includes(u.hostname)||u.protocol==='data:'?r.continue():r.abort()});
   await ctx.addInitScript(()=>{localStorage.setItem('nabiad_lang','en');localStorage.setItem('nabiad_theme','light')});
   const pg=await ctx.newPage(),errors=[];pg.on('pageerror',e=>errors.push(e.message));
   try{
    await pg.goto(base+'/#/admin?tab=usr');await pg.locator('#em').waitFor();
    assert.equal(await pg.locator('.shell').count(),0);pass('unsigned browser deep-link denied '+width+'px');
    await pg.locator('#em').fill(user.email);await pg.locator('#pw').fill(user.password);await pg.locator('#lb').click();
    if(admin){
     await pg.locator('#mf-c').waitFor({timeout:30000});assert.equal(await pg.locator('.shell').count(),0);pass('Admin deep-link blocked at MFA '+width+'px');
     await pg.screenshot({path:path.join(out,'auth-mfa-'+width+'.png')});
     await pg.locator('#mf-c').fill(await freshCode(secret));
    }
    await pg.locator('.shell').waitFor({timeout:60000});await pg.waitForTimeout(3200);await pg.keyboard.press('Escape');
    const permitted=await pg.evaluate(()=>allowed());
    assert.equal(permitted.includes('admin'),admin);
    const actual=await pg.evaluate(()=>CUR);assert.equal(actual==='admin',admin);
    assert.ok(!errors.length,errors.join('; '));
    await pg.screenshot({path:path.join(out,(admin?'auth-admin-':'auth-staff-')+width+'.png')});
    pass((admin?'AAL2 Admin opens protected Admin route ':'Staff direct Admin hash denied; permitted page displayed ')+width+'px');
   }catch(e){await pg.screenshot({path:path.join(out,'auth-failure-'+(admin?'admin':'staff')+'-'+width+'.png')}).catch(()=>{});throw e}
   finally{await ctx.close()}
  }
 }finally{await browser.close();srv.close()}
}
module.exports={run};
