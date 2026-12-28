/* Real disposable Supabase Auth + PostgREST acceptance. No production endpoints. */
const assert=require('node:assert/strict');
const crypto=require('node:crypto');
const {createClient}=require('@supabase/supabase-js');
const url=process.env.API_URL, key=process.env.ANON_KEY, serviceKey=process.env.SERVICE_ROLE_KEY;
assert.match(url||'',/^http:\/\/(127\.0\.0\.1|localhost):54321$/);
assert.ok(key&&serviceKey);
const client=k=>createClient(url,k,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
const service=client(serviceKey);
const anon=client(key);
const password=crypto.randomBytes(24).toString('base64url')+'Aa1!';
let n=0;
const pass=s=>console.log('PASS '+(++n)+' '+s);
function ok(r){if(r.error)throw Error(r.error.code+': '+r.error.message);return r.data;}
async function denied(p,label,code){const r=await p;assert.ok(r.error,'Unexpected success: '+label);if(code)assert.equal(r.error.code,code,label);pass(label);}
function code(secret){let bits=0,value=0,bytes=[];for(const c of secret.replace(/=/g,'').toUpperCase()){const v='ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c);assert.ok(v>=0);value=(value<<5)|v;bits+=5;if(bits>=8){bytes.push((value>>>(bits-8))&255);bits-=8;}}const count=Buffer.alloc(8);count.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));const h=crypto.createHmac('sha1',Buffer.from(bytes)).update(count).digest();return String((h.readUInt32BE(h[19]&15)&0x7fffffff)%1e6).padStart(6,'0');}
async function user(role,active=true,profile=true){
  const email=role+'-'+crypto.randomBytes(4).toString('hex')+'@mfg.invalid';
  const {user:u}=ok(await service.auth.admin.createUser({email,password,email_confirm:true}));
  if(profile)ok(await service.from('profiles').insert({id:u.id,email,name:'Synthetic '+role,role,active}));
  const c=client(key);ok(await c.auth.signInWithPassword({email,password}));return {c,u,email};
}
async function mfa(c){
  const f=ok(await c.auth.mfa.enroll({factorType:'totp',friendlyName:'Disposable TOTP'}));
  if(Date.now()%30000>26000)await new Promise(r=>setTimeout(r,5000));
  ok(await c.auth.mfa.challengeAndVerify({factorId:f.id,code:code(f.totp.secret)}));
  const s=ok(await c.auth.getSession()).session;
  assert.equal(JSON.parse(Buffer.from(s.access_token.split('.')[1],'base64url')).aal,'aal2');
  return s;
}
const snap=async c=>ok(await c.rpc('coo_mfg_snapshot'));
const args=(kind,row,rev,edit=false)=>({p_kind:kind,p_row:row,p_expected_revision:rev,p_is_edit:edit});
async function run(){
  const admin=await user('admin'), staff=await user('staff'), boss=await user('boss'), sales=await user('sales'), inactive=await user('staff',false), noProfile=await user('staff',true,false);
  await denied(anon.rpc('coo_mfg_snapshot'),'anonymous RPC denied');
  await denied(admin.c.rpc('coo_mfg_snapshot'),'admin AAL1 denied','42501');
  const adminSession=await mfa(admin.c);pass('real admin TOTP AAL2');
  assert.equal((await snap(admin.c)).revision,0);pass('empty disposable snapshot');
  await denied(staff.c.rpc('coo_mfg_snapshot'),'ungranted staff denied','42501');
  await denied(sales.c.rpc('coo_mfg_snapshot'),'sales denied','42501');
  await denied(inactive.c.rpc('coo_mfg_snapshot'),'inactive profile denied','42501');
  await denied(noProfile.c.rpc('coo_mfg_snapshot'),'missing profile denied','42501');
  await denied(boss.c.rpc('coo_mfg_snapshot'),'boss AAL1 denied','42501');
  await mfa(boss.c);assert.equal((await snap(boss.c)).can_write,false);pass('boss AAL2 read only');
  await denied(staff.c.rpc('coo_mfg_set_staff_access',{p_user_id:staff.u.id,p_read:true,p_write:true}),'staff cannot self-grant','42501');
  const grant=async(read,write)=>ok(await admin.c.rpc('coo_mfg_set_staff_access',{p_user_id:staff.u.id,p_read:read,p_write:write}));
  await denied(admin.c.rpc('coo_mfg_set_staff_access',{p_user_id:sales.u.id,p_read:true,p_write:true}),'cannot grant sales');
  await grant(true,false);assert.equal((await snap(staff.c)).can_write,false);pass('admin grants read-only staff');
  const factory={id:'F-01',name:'Synthetic Rupganj Factory',location:'Test site',status:'Active'};
  await denied(staff.c.rpc('coo_mfg_save',args('factories',factory,0)),'staff read-only write denied','42501');
  await denied(boss.c.rpc('coo_mfg_save',args('factories',factory,0)),'boss write denied','42501');
  await grant(true,true);assert.equal((await snap(staff.c)).can_write,true);pass('admin grants staff write');
  const save=async(kind,row,edit=false,c=admin.c)=>{const before=await snap(c);const after=ok(await c.rpc('coo_mfg_save',args(kind,row,before.revision,edit)));assert.equal(after.revision,before.revision+1);return after;};
  const fails=async(kind,row,label,edit=false)=>{const before=await snap(admin.c);await denied(admin.c.rpc('coo_mfg_save',args(kind,row,before.revision,edit)),label);assert.deepEqual(await snap(admin.c),before,'failed mutation must roll back');};
  await save('factories',factory,false,staff.c);pass('staff inserts factory via RPC');
  await fails('factories',factory,'duplicate identifier blocked');
  await fails('factories',{...factory,extra:'x'},'unknown field rejected',true);
  await save('factories',{...factory,name:'Synthetic Shared Factory'},true);pass('edit persists');
  for(const [id,product] of [['L-COIL','Mosquito Coil'],['L-WASH','Washing Powder']])await save('lines',{id,name:product+' Line',factory:'F-01',product,capacity:1000,status:'Active'});
  await save('warehouses',{id:'WH-RM',name:'Raw Material Store',factory:'F-01',type:'Raw material',status:'Active'});
  await save('warehouses',{id:'WH-FG',name:'Finished Goods Store',factory:'F-01',type:'Finished goods',status:'Active'});
  const mat={id:'RM-01',name:'Synthetic powder',warehouse:'WH-RM',uom:'kg',opening:100,rate:20,reorder:10};
  await save('materials',mat);await fails('materials',{...mat,id:'BAD',warehouse:'WH-FG'},'finished goods warehouse rejected');
  await save('materials',{...mat,id:'RM-02',name:'Synthetic binder',rate:10});
  await fails('materials',{...mat,rate:-1},'negative rate rejected',true);
  const bom={id:'B-01',line:'L-COIL',version:'1',output:100,uom:'pack',status:'Released',components:[{material:'RM-01',qty:80},{material:'RM-02',qty:20}]};
  await save('boms',bom);await save('boms',{...bom,id:'B-02',line:'L-WASH',uom:'kg'});pass('separate versioned BOMs');
  const order={id:'PO-01',bom:'B-01',date:'2026-12-28',planned:100,actual:0,labor:100,overhead:50,status:'Released'};
  await save('orders',order);await fails('boms',{...bom,output:101},'referenced BOM immutable',true);
  await fails('orders',{...order,status:'Completed',actual:90},'completion without material issue denied',true);
  const issue={id:'I-01',order:'PO-01',material:'RM-01',qty:60,rate:20};
  await fails('consumption',{...issue,rate:1},'forged issue rate rejected');
  const rev=(await snap(admin.c)).revision;
  const incoming=[issue,{...issue,id:'I-02'}];
  // Independent simultaneous HTTP requests bypass the SDK's per-session locks.
  const request=async row=>{
    const response=await fetch(url+'/rest/v1/rpc/coo_mfg_save',{
      method:'POST',headers:{apikey:key,Authorization:'Bearer '+adminSession.access_token,'Content-Type':'application/json'},
      body:JSON.stringify(args('consumption',row,rev)),signal:AbortSignal.timeout(20000)
    });
    let body;try{body=await response.json();}catch{body={};}
    return {ok:response.ok,status:response.status,code:body.code};
  };
  const outcomes=await Promise.all(incoming.map(request));
  console.log('Concurrent RPC outcomes: '+JSON.stringify(outcomes));
  assert.equal(outcomes.filter(r=>r.ok).length,1,'exactly one success');
  assert.equal(outcomes.filter(r=>r.status===409&&r.code==='PT409').length,1,'exactly one stale revision 409');pass('concurrent same revision exactly one write');
  const s=await snap(admin.c), winner=s.data.consumption[0];assert.equal(s.data.consumption.length,1);
  await fails('consumption',{...issue,id:'I-RETRY'},'retry cannot over-issue stock');
  await save('consumption',{id:'I-BINDER',order:'PO-01',material:'RM-02',qty:20,rate:10});
  const waste={id:'W-01',consumption:winner.id,qty:5,reason:'Synthetic process loss'};
  await save('wastage',waste);await fails('wastage',{...waste,id:'W-02',qty:60},'cumulative waste cap');
  await fails('consumption',{...winner,qty:4},'issue cannot shrink below recorded waste',true);
  await save('orders',{...order,status:'Completed',actual:90},true);pass('completed order with required issued components');
  await fails('consumption',{...winner,qty:61},'completed issue immutable',true);
  await fails('orders',{...order,status:'Completed',actual:91},'completed order immutable',true);
  const done=await snap(admin.c);assert.equal(done.data.consumption.reduce((a,x)=>a+x.qty*x.rate,0),1400);assert.equal(done.data.orders[0].actual,90);assert.deepEqual(done.data.costing[0],{id:'PO-01',material:'1400.00',waste:'100.00',labor:'100.00',overhead:'50.00',total:'1550.00',unit:'17.22'});pass('server decimal costing: 1400 material + 100 labor + 50 overhead = 1550, waste included, unit 17.22');
  const raw=await fetch(url+'/rest/v1/factories?select=*',{headers:{apikey:key,Authorization:'Bearer '+adminSession.access_token,'Accept-Profile':'coo_mfg'}});
  assert.ok(!raw.ok);pass('private schema direct PostgREST denied');
  const token=adminSession.access_token;const pieces=token.split('.');pieces[2]=(pieces[2][0]==='A'?'B':'A')+pieces[2].slice(1);
  const tamper=await fetch(url+'/rest/v1/rpc/coo_mfg_snapshot',{method:'POST',headers:{apikey:key,Authorization:'Bearer '+pieces.join('.'),'Content-Type':'application/json'},body:'{}'});
  assert.equal(tamper.status,401);pass('tampered JWT rejected by gateway');
  await grant(false,false);await denied(staff.c.rpc('coo_mfg_snapshot'),'permission revocation immediate','42501');
  await grant(true,true);const beforeMfa=ok(await staff.c.auth.getSession()).session.access_token;
  await mfa(staff.c);
  const stale=await fetch(url+'/rest/v1/rpc/coo_mfg_snapshot',{method:'POST',headers:{apikey:key,Authorization:'Bearer '+beforeMfa,'Content-Type':'application/json'},body:'{}'});
  assert.ok(!stale.ok);pass('verified staff factor blocks previous AAL1 token');
  const bossSession=ok(await boss.c.auth.getSession()).session;ok(await boss.c.auth.signOut({scope:'global'}));
  const revoked=await fetch(url+'/rest/v1/rpc/coo_mfg_snapshot',{method:'POST',headers:{apikey:key,Authorization:'Bearer '+bossSession.access_token,'Content-Type':'application/json'},body:'{}'});
  assert.ok(!revoked.ok);pass('signed-out session cannot use surviving JWT');
  // Deactivation must take effect even with a previously authenticated token.
  ok(await service.from('profiles').update({active:false}).eq('id',staff.u.id));
  await denied(staff.c.rpc('coo_mfg_snapshot'),'profile deactivation immediate','42501');
  ok(await service.from('profiles').update({active:true}).eq('id',staff.u.id));
  assert.equal((await snap(staff.c)).can_write,true);pass('reactivation preserves authorized staff grant');
  const target=await user('staff');
  ok(await admin.c.rpc('coo_mfg_set_staff_access',{p_user_id:target.u.id,p_read:true,p_write:false}));
  ok(await service.from('profiles').delete().eq('id',target.u.id));
  await denied(target.c.rpc('coo_mfg_snapshot'),'profile removal clears grant and rejects JWT','42501');
  console.log('API acceptance complete: '+n+' checks');
  await require('./browser.cjs').run({url,key,admin,session:ok(await admin.c.auth.getSession()).session,staff,service,snap,pass});
}
run().catch(e=>{console.error('FAIL:',e.message);process.exitCode=1;});
