/* Genuine GoTrue JWTs, MFA, PostgREST and combined admin/MFG tests. */
const assert=require('node:assert/strict'), crypto=require('node:crypto'), fs=require('node:fs');
const {createClient}=require('@supabase/supabase-js');
const {API_URL:url, ANON_KEY:key, SERVICE_ROLE_KEY:serviceKey, REL_SEED}=process.env;
assert.match(url,/^http:\/\/(localhost|127\.0\.0\.1):54321$/);
const seed=JSON.parse(fs.readFileSync(REL_SEED,'utf8'));
const client=k=>createClient(url,k,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
const service=client(serviceKey), anon=client(key), owner=client(key);
let n=0;const pass=s=>console.log('PASS '+(++n)+' '+s);
const ok=r=>{if(r.error)throw Error((r.error.code||'')+': '+r.error.message);return r.data};
async function deny(p,s,code){const r=await p;assert.ok(r.error,'unexpected success: '+s);if(code)assert.equal(r.error.code,code,s);pass(s)}
function totp(secret){let bits=0,v=0,b=[];for(const c of secret.replace(/=/g,'').toUpperCase()){v=(v<<5)|'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c);bits+=5;if(bits>=8){b.push((v>>>(bits-8))&255);bits-=8}}const x=Buffer.alloc(8);x.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));const h=crypto.createHmac('sha1',Buffer.from(b)).update(x).digest();return String((h.readUInt32BE(h[19]&15)&0x7fffffff)%1e6).padStart(6,'0')}
async function freshCode(secret){if(Date.now()%30000>25000)await new Promise(r=>setTimeout(r,6000));return totp(secret)}
async function mfa(c){const f=ok(await c.auth.mfa.enroll({factorType:'totp',friendlyName:'Disposable TOTP'}));ok(await c.auth.mfa.challengeAndVerify({factorId:f.id,code:await freshCode(f.totp.secret)}));const s=ok(await c.auth.getSession()).session;assert.equal(JSON.parse(Buffer.from(s.access_token.split('.')[1],'base64url')).aal,'aal2');return {s,secret:f.totp.secret}}
const rpc=(name,args={})=>owner.rpc(name,args);
async function create(role){const email=role+'-'+crypto.randomBytes(4).toString('hex')+'@example.test';const password=crypto.randomBytes(18).toString('base64url')+'Aa1!';const id=ok(await rpc('admin_create_user',{p_email:email,p_password:password,p_name:'Synthetic '+role,p_role:role}));const c=client(key);ok(await c.auth.signInWithPassword({email,password}));const p=ok(await c.from('profiles').select('id,email,role,active').eq('id',id).single());assert.deepEqual(p,{id,email,role,active:true});pass('Admin RPC creates '+role+'; genuine GoTrue login and linked profile');return {id,email,password,c}}
async function httpRpc(token,name,args={}){const r=await fetch(url+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:key,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(args)});return {status:r.status,body:await r.json().catch(()=>null)}}
async function run(){
 ok(await owner.auth.signInWithPassword({email:seed.email,password:seed.password}));
 const ownerId=seed.ids[0], locked=seed.ids[1];
 const calls={admin_create_user:{p_email:'negative@example.test',p_password:'Synthetic123!',p_name:'Negative',p_role:'staff'},admin_delete_user:{p_user:locked},admin_log_view_as:{p_target:locked,p_event:'view_as_start'},admin_login_status:{},admin_reset_login_verification:{p_user:locked,p_what:'email'},admin_revoke_sessions:{p_user:locked,p_session:null},admin_set_avatar:{p_user:locked,a:null},admin_set_email:{p_user:locked,p_email:'negative@example.test'},admin_set_password:{p_user:locked,p_password:'Synthetic123!'},admin_set_sales_groups:{p_user:locked,p_company:'Synthetic Co',p_groups:['A']},admin_view_as_scope:{p_target:locked},admin_user_security:{},admin_sessions:{p_user:locked},admin_reset_2fa:{p_user:locked},admin_set_module_access:{target_id:locked,config:{}},admin_set_login_policy:{p_email:false,p_phone:false,p_2fa:false}};
 for(const [fn,args] of Object.entries(calls)){await deny(anon.rpc(fn,args),'anonymous denied '+fn);await deny(owner.rpc(fn,args),'AAL1 denied '+fn)}
 const {s:session,secret}=await mfa(owner);pass('real owner AAL2 with TOTP');
 assert.ok(Array.isArray(ok(await rpc('admin_user_security'))));pass('owner AAL2 authorized');
 const staff=await create('staff'), boss=await create('boss'), sales=await create('sales'), admin=await create('admin');
 await mfa(boss.c); const {s:adminSession}=await mfa(admin.c);
 for(const actor of [staff,boss,sales])for(const [fn,args] of Object.entries(calls))await deny(actor.c.rpc(fn,args),actor.email.split('-')[0]+' denied '+fn);
 await deny(rpc('admin_create_user',{...calls.admin_create_user,p_email:null}),'null email rejected');
 await deny(rpc('admin_create_user',{...calls.admin_create_user,p_email:staff.email}),'duplicate email rejected');
 await deny(rpc('admin_create_user',{...calls.admin_create_user,p_password:'short'}),'short password rejected');
 await deny(rpc('admin_create_user',{...calls.admin_create_user,p_password:'x'.repeat(73)}),'overlong password rejected');
 await deny(rpc('admin_create_user',{...calls.admin_create_user,p_role:null}),'missing role rejected');
 await deny(rpc('admin_delete_user',{p_user:ownerId}),'owner deletion blocked');
 await deny(rpc('admin_delete_user',{p_user:locked}),'historical deletion blocked');
 await deny(rpc('admin_delete_user',{p_user:staff.id}),'active user deletion blocked');
 for(const id of [ownerId,locked])await deny(owner.from('profiles').update({active:id===locked}).eq('id',id).select(),'protected direct profile update');
 const escalation=await staff.c.from('profiles').update({role:'admin'}).eq('id',staff.id).select();assert.ok(escalation.error||escalation.data.length===0);assert.equal(ok(await staff.c.from('profiles').select('role').eq('id',staff.id).single()).role,'staff');pass('staff direct privilege escalation denied or zero affected rows');
 await deny(owner.from('audit_log').insert({user_name:'fake',tbl:'users',action:'update',row_key:'fake'}),'direct audit forgery blocked');
 await deny(owner.from('sales_group_access').insert({user_id:sales.id,company:'Synthetic Co',grp:'A'}),'direct sales grant blocked');
 await deny(owner.from('user_avatars').upsert({user_id:staff.id,img:'fake'}),'direct avatar write blocked');
 ok(await rpc('admin_set_avatar',{p_user:staff.id,a:'data:image/png;base64,AA=='}));ok(await rpc('admin_set_avatar',{p_user:staff.id,a:null}));pass('avatar set/remove via guarded RPC');
 ok(await rpc('admin_set_module_access',{target_id:staff.id,config:{bank:{entry:true,edit:false}}}));await deny(rpc('admin_set_module_access',{target_id:staff.id,config:[]}), 'invalid module access rejected');await deny(rpc('admin_set_module_access',{target_id:staff.id,config:{accounts:{read:true}}}), 'unknown module access rejected');pass('module access mutation');
 ok(await rpc('admin_set_login_policy',{p_email:false,p_phone:false,p_2fa:false}));assert.ok(Array.isArray(ok(await rpc('admin_login_status'))));pass('login policy and sales verification list');
 assert.equal(ok(await rpc('admin_set_sales_groups',{p_user:sales.id,p_company:'Synthetic Co',p_groups:['A','A','B']})),2);const scope=ok(await rpc('admin_view_as_scope',{p_target:sales.id}));assert.equal(scope.scoped,true);ok(await rpc('admin_log_view_as',{p_target:sales.id,p_event:'view_as_start'}));ok(await rpc('admin_log_view_as',{p_target:sales.id,p_event:'view_as_end'}));pass('sales group deduplication, View As scope and audit start/end');
 // Real finance RLS check with entirely synthetic account and cheque.
 const account={code:'REL001',holder:'Synthetic COO',bank:'Synthetic Bank',branch:'Test',acno:'000-test',type:'Current',daily:true,status:'Active',sort:1};
 ok(await owner.from('accounts').insert(account));assert.equal(ok(await boss.c.from('accounts').select('code').eq('code',account.code)).length,1);pass('finance table Admin insert and Boss read');
 const forbidden=await staff.c.from('accounts').update({bank:'Forbidden'}).eq('code',account.code).select();assert.ok(forbidden.error||!forbidden.data.length);pass('Staff cannot edit account master');
 await deny(sales.c.from('accounts').select('code'),'Sales PostgREST finance scope denied');
 const directEmail='signup-'+crypto.randomBytes(4).toString('hex')+'@example.test';
 const signup=ok(await anon.auth.signUp({email:directEmail,password:'SyntheticStrong123!',options:{data:{role:'admin',name:'Synthetic Signup'}}}));
 const signupProfile=ok(await service.from('profiles').select('role,active').eq('id',signup.user.id).single());
 assert.deepEqual(signupProfile,{role:'staff',active:false});pass('direct Auth signup never self-provisions privileges');
 const newPassword=crypto.randomBytes(22).toString('base64url')+'Aa1!';
 ok(await rpc('admin_set_password',{p_user:staff.id,p_password:newPassword}));await deny(client(key).auth.signInWithPassword({email:staff.email,password:staff.password}),'old password invalid');ok(await staff.c.auth.signInWithPassword({email:staff.email,password:newPassword}));pass('new password authenticates');
 const newEmail='changed-'+crypto.randomBytes(4).toString('hex')+'@example.test';
 ok(await rpc('admin_set_email',{p_user:staff.id,p_email:newEmail}));await deny(client(key).auth.signInWithPassword({email:staff.email,password:newPassword}),'old email invalid');ok(await staff.c.auth.signInWithPassword({email:newEmail,password:newPassword}));pass('new email authenticates');
 ok(await rpc('admin_reset_login_verification',{p_user:sales.id,p_what:'email'}));pass('sales email verification reset');
 const sessions=ok(await rpc('admin_sessions',{p_user:admin.id}));assert.ok(sessions.length>0);pass('live session listing');
 ok(await rpc('admin_revoke_sessions',{p_user:admin.id,p_session:null}));assert.ok((await httpRpc(adminSession.access_token,'admin_user_security')).status>=400);pass('revoked AAL2 JWT cannot execute Admin RPC');
 ok(await admin.c.auth.signInWithPassword({email:admin.email,password:admin.password}));
 ok(await rpc('admin_reset_2fa',{p_user:admin.id}));assert.equal(ok(await rpc('admin_user_security')).find(x=>x.user_id===admin.id).has_2fa,false);pass('MFA reset removes factor and sessions');
 const renewed=ok(await owner.auth.refreshSession()).session;assert.equal(JSON.parse(Buffer.from(renewed.access_token.split('.')[1],'base64url')).aal,'aal2');assert.ok(Array.isArray(ok(await rpc('admin_user_security'))));pass('real AAL2 refresh preserves guarded access');
 const pieces=session.access_token.split('.');pieces[2]=(pieces[2][0]==='A'?'B':'A')+pieces[2].slice(1);assert.equal((await httpRpc(pieces.join('.'),'admin_user_security')).status,401);pass('tampered JWT rejected by PostgREST');
 // Cross-module: full existing profile and guard are in effect, no standalone profile fixture.
 await deny(staff.c.rpc('coo_mfg_snapshot'),'ungranted staff denied MFG');
 ok(await rpc('coo_mfg_set_staff_access',{p_user_id:staff.id,p_read:true,p_write:true}));
 const initial=ok(await staff.c.rpc('coo_mfg_snapshot'));assert.equal(initial.can_write,true);pass('PR4-created user receives MFG authorization');
 const args={p_kind:'factories',p_row:{id:'F-REL',name:'Synthetic Reconciliation Factory',location:'Test',status:'Active'},p_expected_revision:initial.revision,p_is_edit:false};
 const staffToken=ok(await staff.c.auth.getSession()).session.access_token;
 const concurrent=await Promise.all([httpRpc(staffToken,'coo_mfg_save',args),httpRpc(staffToken,'coo_mfg_save',{...args,p_row:{...args.p_row,id:'F-REL2'}})]);
 assert.deepEqual(concurrent.map(x=>x.status).sort(),[200,409]);pass('combined schema concurrent MFG writes: one success, one stale revision');
 // Group mutation racing account deactivation: operations serialize on the profile row.
 const competing=await Promise.all([rpc('admin_set_sales_groups',{p_user:sales.id,p_company:'Synthetic Co',p_groups:['C']}),owner.from('profiles').update({active:false}).eq('id',sales.id).select('id,active')]);
 assert.ok(!competing[1].error&&competing[1].data.length===1);pass('concurrent sales groups/profile deactivation completes without partial profile');
 ok(await owner.from('profiles').update({active:false}).eq('id',staff.id).select().single());
 await deny(staff.c.rpc('coo_mfg_snapshot'),'deactivated profile denies existing MFG JWT');
 ok(await rpc('admin_delete_user',{p_user:staff.id}));assert.ok((await service.auth.admin.getUserById(staff.id)).error);pass('inactive synthetic account deletion removes Auth user');
 const audit=ok(await service.from('audit_log').select('user_name,tbl,action,row_key,old,new').eq('tbl','users'));
 assert.ok(audit.some(x=>x.new?.event==='user_created'));assert.ok(audit.some(x=>x.new?.event==='view_as_end'));
 assert.ok(!JSON.stringify(audit).includes(newPassword)&&!JSON.stringify(audit).includes(session.access_token));pass('audit events recorded without password or JWT');
 console.log('Admin + cross-module API acceptance: '+n+' checks');
 await require('./browser.cjs').run({url,key,seed,secret,freshCode,pass});
}
run().catch(e=>{console.error('FAIL:',e.message);process.exitCode=1});
