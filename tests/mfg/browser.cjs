/* Real disposable backend, native COO shell. Test-only boot adapter avoids unrelated finance tables. */
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),http=require('node:http');
const {chromium}=require('playwright');
exports.run=async({url,key,admin,session,staff,snap,pass})=>{
  const root=process.env.MFG_BROWSER_ROOT,out=process.env.MFG_ARTIFACTS;
  assert.ok(root&&out);fs.mkdirSync(out,{recursive:true});
  let index=fs.readFileSync('index.html','utf8').replace(/connect-src 'self'[^;]+;/,"connect-src 'self' "+url+";").replace(/<link id="nabiad-fonts"[^>]*>/,'');
  fs.writeFileSync(path.join(root,'index.html'),index);
  const config={ALLOW_DEMO:false,MANUFACTURING_ENABLED:true,SUPABASE_URL:url,SUPABASE_ANON_KEY:key,START_DATE:'2026-01-01',PENDING_ALERT_DAYS:3,CLOSING_REMIND_HOUR:17,SKIP_FRIDAY:true};
  fs.writeFileSync(path.join(root,'config.js'),'window.NABIAD_CONFIG='+JSON.stringify(config)+';');
  const app=path.join(root,'src/app.js');let src=fs.readFileSync(app,'utf8');
  const boot='if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot, { once: true });\nelse boot();';
  assert.ok(src.includes(boot));
  const adapter=async function(){
    try{
      startI18n();PERF.off=true;
      await loadScript("vendor/supabase.js");
      sb=window.supabase.createClient(CFG.SUPABASE_URL,CFG.SUPABASE_ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
      const r=await sb.auth.setSession(window.__MFG_TEST_SESSION);
      delete window.__MFG_TEST_SESSION;
      if(r.error)throw r.error;
      S.me={id:r.data.user.id,email:r.data.user.email,name:"Synthetic "+window.__MFG_TEST_ROLE,role:window.__MFG_TEST_ROLE,active:true};
      S.loaded=true;shell();await route();
    }catch(e){document.getElementById("app").textContent="Fixture boot failed: "+e.message;throw e;}
  };
  src=src.replace(boot,'document.addEventListener("DOMContentLoaded", '+adapter.toString()+', {once:true});');
  fs.writeFileSync(app,src);
  const mime={'.js':'application/javascript','.html':'text/html','.css':'text/css','.svg':'image/svg+xml','.png':'image/png','.json':'application/json','.ico':'image/x-icon'};
  const server=http.createServer((req,res)=>{
    const name=decodeURIComponent(new URL(req.url,'http://127.0.0.1').pathname);
    const file=path.resolve(root,'.'+(name==='/'?'/index.html':name));
    if(!file.startsWith(path.resolve(root)+path.sep)){res.writeHead(403);return res.end();}
    fs.readFile(file,(e,d)=>{if(e){res.writeHead(404);return res.end();}res.writeHead(200,{'Content-Type':mime[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store'});res.end(d);});
  });
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const origin='http://127.0.0.1:'+server.address().port,errors=[];let browser;
  try{browser=await chromium.launch({headless:true});}catch(e){await new Promise(r=>server.close(r));throw e;}
  const context=async(role,s,viewport)=>{
    const ctx=await browser.newContext({viewport,serviceWorkers:'block',locale:'en-US',reducedMotion:'reduce'});
    await ctx.route('**/*',r=>{const u=new URL(r.request().url());return [origin,url].includes(u.origin)||['data:','blob:'].includes(u.protocol)?r.continue():r.abort();});
    await ctx.addInitScript(({role,access_token,refresh_token})=>{window.__MFG_TEST_ROLE=role;window.__MFG_TEST_SESSION={access_token,refresh_token};localStorage.setItem('nabiad_lang','en');},{role,access_token:s.access_token,refresh_token:s.refresh_token});
    const p=await ctx.newPage();p.on('pageerror',e=>errors.push(e.message));await p.goto(origin+'/#/mfgdash');await p.locator('.mf-banner').waitFor({timeout:30000});return {ctx,p};
  };
  const screenshot=async(p,name)=>p.screenshot({path:path.join(out,name+'.png'),fullPage:p.viewportSize().width>600,animations:'disabled'});
  try{
    const {ctx,p}=await context('admin',session,{width:1440,height:1000});
    assert.equal(await p.locator('[data-g="mfg"] a').count(),12);pass('native sidebar has 12 manufacturing routes');
    await screenshot(p,'01-dashboard-desktop');
    await p.locator('#mf-access').click();
    const staffRow=p.locator('#mf-access-list tbody tr').filter({hasText:staff.email});
    await staffRow.locator('select').selectOption('read');
    await p.locator('#mf-access-list tbody tr').first().waitFor({state:'visible'});await screenshot(p,'07-staff-access');
    await staffRow.locator('button').click();
    await p.getByText('Manufacturing permission saved',{exact:true}).waitFor();
    assert.equal((await snap(staff.c)).can_write,false);pass('staff permission updated using admin UI');
    await p.locator('#mf-access-close').click();
    const staffSession=(await staff.c.auth.getSession()).data.session;
    const staffBrowser=await context('staff',staffSession,{width:1440,height:1000});
    await staffBrowser.p.locator('[data-k=mfgfact]').click();await staffBrowser.p.locator('#mf-results').waitFor();
    assert.equal(await staffBrowser.p.locator('#mf-add').count(),0);
    assert.equal(await staffBrowser.p.locator('[data-edit]').count(),0);
    await screenshot(staffBrowser.p,'08-staff-read-only');
    await staffBrowser.ctx.close();pass('staff read-only browser hides mutation controls');
    await p.locator('[data-k=mfgfact]').click();await p.locator('#mf-add').waitFor();
    await p.locator('#mf-add').click();await p.locator('[name=id]').fill('F-BROWSER');await p.locator('[name=name]').fill('Browser synthetic factory');await p.locator('[name=location]').fill('Browser test site');
    await screenshot(p,'02-add-factory');await p.locator('#mf-save').click();
    await p.getByText('Browser synthetic factory',{exact:true}).waitFor();assert.ok((await snap(admin.c)).data.factories.some(x=>x.id==='F-BROWSER'));pass('browser save persists through real RPC');
    await p.locator('#mf-filter').selectOption('Active');pass('status filter works');await p.locator('#mf-search').fill('Browser synthetic');assert.equal(await p.locator('.mf-table tbody tr').count(),1);pass('search filters rows');
    await p.locator('.mf-table tbody button').click();await p.locator('[name=name]').fill('Browser updated factory');await p.locator('#mf-save').click();
    await p.locator('#mf-form').waitFor({state:'detached'});await p.locator('#mf-search').fill('');await p.getByText('Browser updated factory',{exact:true}).waitFor();assert.ok((await snap(admin.c)).data.factories.some(x=>x.name==='Browser updated factory'));pass('browser edit persists');
    for(const k of ['mfglines','mfgcoil','mfgpowder','mfgraw','mfgwh','mfgbom','mfgorders','mfgconsume','mfgwaste','mfgcost']){
      await p.locator('[data-k='+k+']').click();await p.locator('.mf-banner').waitFor();await p.waitForFunction(()=>!document.querySelector('#view .skel'));
      assert.ok(await p.locator('#view').innerText());pass('native route '+k);
      if(['mfgraw','mfgorders','mfgcost'].includes(k))await screenshot(p,'desktop-'+k);
    }
    await p.locator('[data-k=mfgbom]').click();await p.locator('#mf-add').click();await screenshot(p,'03-bom-editor');await p.locator('#mf-cancel').click();await ctx.close();
    const mobile=await context('admin',session,{width:390,height:844});
    await screenshot(mobile.p,'04-dashboard-mobile');await mobile.p.locator('#more').click();
    await mobile.p.locator('.sheet2 .sh-sec').filter({hasText:'Manufacturing'}).scrollIntoViewIfNeeded();await screenshot(mobile.p,'05-mobile-more');
    await mobile.p.locator('.sheet2 a[href="#/mfgorders"]').click();await mobile.p.locator('.sheet2').waitFor({state:'detached'});await mobile.p.locator('#mf-results').waitFor();await screenshot(mobile.p,'06-mobile-orders');
    assert.ok(await mobile.p.locator('.mf-table thead').evaluate(el=>getComputedStyle(el).display==='none'));
    assert.ok(await mobile.p.locator('.mf-table').evaluate(el=>el.scrollWidth<=el.clientWidth+2));pass('mobile production register uses native cards without horizontal scrolling');
    assert.ok(await mobile.p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+2));pass('mobile More navigation and viewport fit');await mobile.ctx.close();
    assert.deepEqual(errors,[]);pass('no uncaught browser exceptions');
  }finally{await browser.close();await new Promise(r=>server.close(r));}
};
