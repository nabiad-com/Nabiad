/* Full-stack security checks against the pinned PR9 disposable reconstruction. No remote URL. */
const assert=require('node:assert/strict'),crypto=require('node:crypto'),fs=require('node:fs'),path=require('node:path'),{execFileSync}=require('node:child_process');
const {createClient}=require('@supabase/supabase-js');
const {API_URL:url,ANON_KEY:key,SERVICE_ROLE_KEY:serviceKey,DB_URL:db,REL_SEED}=process.env;
assert.match(url,/^http:\/\/(127\.0\.0\.1|localhost):54321$/);
assert.match(db,/^postgresql:\/\/postgres:[^@]+@(127\.0\.0\.1|localhost):54322\/postgres$/);
const root=path.resolve(__dirname,'../..'), seed=JSON.parse(fs.readFileSync(REL_SEED,'utf8'));
const client=k=>createClient(url,k,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
const owner=client(key), service=client(serviceKey),anon=client(key);
const ok=r=>{if(r.error)throw Error((r.error.code||'')+': '+r.error.message);return r.data};
let n=0;const pass=s=>console.log('PASS '+(++n)+' '+s);
const uid=x=>{assert.match(x,/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/);return x};
const sql=s=>execFileSync('psql',[db,'-X','-q','-v','ON_ERROR_STOP=1','-c',s],{encoding:'utf8',stdio:['ignore','pipe','pipe']});
function totp(secret){let bits=0,v=0,b=[];for(const c of secret.replace(/=/g,'').toUpperCase()){v=(v<<5)|'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c);bits+=5;if(bits>=8){b.push((v>>>(bits-8))&255);bits-=8}}const x=Buffer.alloc(8);x.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));const h=crypto.createHmac('sha1',Buffer.from(b)).update(x).digest();return String((h.readUInt32BE(h[19]&15)&0x7fffffff)%1e6).padStart(6,'0')}
async function freshCode(secret){if(Date.now()%30000>25000)await new Promise(r=>setTimeout(r,6000));return totp(secret)}
async function mfa(c){const f=ok(await c.auth.mfa.enroll({factorType:'totp',friendlyName:'Disposable TOTP'}));ok(await c.auth.mfa.challengeAndVerify({factorId:f.id,code:await freshCode(f.totp.secret)}));const s=ok(await c.auth.getSession()).session;assert.equal(claim(s).aal,'aal2');return {s,secret:f.totp.secret}}
function claim(s){return JSON.parse(Buffer.from(s.access_token.split('.')[1],'base64url'))}
const role=async c=>ok(await c.rpc('my_role'));
const token=async c=>ok(await c.auth.getSession()).session.access_token;
const http=async(t,resource,args)=>{const r=await fetch(url+'/rest/v1/'+resource,{method:args?'POST':'GET',headers:{apikey:key,Authorization:'Bearer '+t,'Content-Type':'application/json'},body:args?JSON.stringify(args):undefined});return {status:r.status,data:await r.json().catch(()=>null)}};
async function blocked(t,label){const r=await http(t,'accounts?select=code&code=eq.AUTHREL');assert.ok(r.status>=400||Array.isArray(r.data)&&r.data.length===0,label);pass(label)}
async function canRead(c,label){assert.equal(ok(await c.from('accounts').select('code').eq('code','AUTHREL')).length,1,label);pass(label)}
async function make(roleName){const email=roleName+'-'+crypto.randomBytes(4).toString('hex')+'@example.test',password=crypto.randomBytes(18).toString('base64url')+'Aa1!';const id=ok(await owner.rpc('admin_create_user',{p_email:email,p_password:password,p_name:'Synthetic '+roleName,p_role:roleName}));const c=client(key);ok(await c.auth.signInWithPassword({email,password}));return {id,email,password,c}}
async function run(){
 let candidate=fs.readFileSync(path.join(root,'database/coo_auth_route_guard.sql'),'utf8');
 const anchors=[...new Set([...candidate.matchAll(/'([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})'/g)].map(x=>x[1]))];
 assert.equal(anchors.length,8);for(let i=0;i<8;i++)candidate=candidate.replaceAll(anchors[i],uid(seed.ids[i]));
 candidate=candidate.replaceAll('coo@nabiad.com','owner@example.test');
 const p=path.join(process.env.RUNNER_TEMP,'coo-role-proposal.sql');fs.writeFileSync(p,candidate,{mode:0o600});
 function apply(){execFileSync('psql',[db,'-X','-q','-v','ON_ERROR_STOP=1','-f',p],{encoding:'utf8',stdio:['ignore','pipe','pipe']})}
 // The real owner fixture has no factor yet. A preflight failure must leave my_role untouched.
 let failed=false;try{apply()}catch(e){failed=String(e.stderr).includes('Verified MFA required')}
 assert.ok(failed,'preflight must reject an unenrolled privileged account');pass('migration preflight rejects privileged account without verified MFA');
 ok(await owner.auth.signInWithPassword({email:seed.email,password:seed.password}));const {secret}=await mfa(owner);
 apply();await new Promise(r=>setTimeout(r,1300));pass('proposal applies to exact full-schema baseline with enrolled owner');
 assert.equal(await role(owner),'admin');pass('verified owner AAL2 resolves admin role');
 ok(await owner.from('accounts').insert({code:'AUTHREL',holder:'Synthetic COO',bank:'Synthetic Bank',branch:'Test',acno:'000-test',type:'Current',daily:true,status:'Active',sort:1}));
 await canRead(owner,'verified owner reads protected Finance row');
 const admin=await make('admin'),boss=await make('boss'),staff=await make('staff'),sales=await make('sales');
 for(const a of [admin,boss]){
  assert.equal(await role(a.c),null);await blocked(await token(a.c),'AAL1 privileged account cannot read protected Finance row');
  const profile=ok(await a.c.from('profiles').select('id,role').eq('id',a.id).single());assert.equal(profile.id,a.id);pass('own profile available for MFA bootstrap only');
 }
 const am=await mfa(admin.c),bm=await mfa(boss.c);
 assert.equal(await role(admin.c),'admin');assert.equal(await role(boss.c),'boss');pass('genuine TOTP verification grants privileged role');
 await canRead(admin.c,'AAL2 admin protected Finance read');await canRead(boss.c,'AAL2 boss protected Finance read');
 const bossWrite=await boss.c.from('accounts').update({bank:'Unauthorized'}).eq('code','AUTHREL').select();assert.ok(bossWrite.error||bossWrite.data.length===0);pass('Boss read-only RLS retained');
 assert.equal(await role(staff.c),'staff');await canRead(staff.c,'Staff without factor retains intended AAL1 access');
 ok(await staff.c.auth.updateUser({data:{role:'admin'}}));assert.equal(await role(staff.c),'staff');pass('self-edited user_metadata cannot grant Admin');
 const staffWrite=await staff.c.from('accounts').update({bank:'Unauthorized'}).eq('code','AUTHREL').select();assert.ok(staffWrite.error||staffWrite.data.length===0);pass('Staff edit denied');
 await blocked(await token(sales.c),'Sales finance scope remains denied');
 const anonR=await anon.from('accounts').select('code');assert.ok(anonR.error||anonR.data.length===0);pass('anonymous data read denied');
 let a1=client(key);ok(await a1.auth.signInWithPassword({email:admin.email,password:admin.password}));assert.equal(await role(a1),null);await blocked(await token(a1),'regular password login after MFA enrollment remains AAL1-denied');
 // Keep the signed JWT and session row; change only the synthetic local session expiry.
 const as=uid(claim(am.s).session_id);sql("UPDATE auth.sessions SET not_after=now()-interval '1 second' WHERE id='"+as+"'");
 assert.equal(await role(admin.c),null);await blocked(am.s.access_token,'expired owned session blocks surviving JWT');
 let denied=await http(am.s.access_token,'rpc/admin_user_security',{});assert.ok(denied.status>=400);pass('expired session also denies PR4 Admin RPC');
 sql("UPDATE auth.sessions SET not_after=NULL WHERE id='"+as+"'");
 assert.equal(await role(admin.c),'admin');pass('valid live session restored in disposable test');
 sql("UPDATE auth.sessions SET user_id='"+uid(boss.id)+"' WHERE id='"+as+"'");
 assert.equal(await role(admin.c),null);await blocked(am.s.access_token,'JWT session belonging to another user denied');
 sql("UPDATE auth.sessions SET user_id='"+uid(admin.id)+"' WHERE id='"+as+"'");
 sql("UPDATE auth.sessions SET aal='aal1' WHERE id='"+as+"'");
 assert.equal(await role(admin.c),null);await blocked(am.s.access_token,'AAL2 JWT with downgraded database session denied');
 sql("UPDATE auth.sessions SET aal='aal2' WHERE id='"+as+"'");
 // Ban without deleting the session proves the server consults Auth account state.
 sql("UPDATE auth.users SET banned_until=now()+interval '1 hour' WHERE id='"+uid(admin.id)+"'");
 assert.equal(await role(admin.c),null);await blocked(am.s.access_token,'banned account cannot use a surviving signed JWT');
 denied=await http(am.s.access_token,'rpc/admin_user_security',{});assert.ok(denied.status>=400);pass('banned AAL2 Admin denied all guarded RPC paths');
 sql("UPDATE auth.users SET banned_until=NULL WHERE id='"+uid(admin.id)+"'");
 const bt=bm.s.access_token;ok(await boss.c.auth.signOut({scope:'global'}));await blocked(bt,'revoked session blocks surviving JWT');
 const sp=await token(staff.c);ok(await owner.from('profiles').update({active:false}).eq('id',staff.id).select().single());await blocked(sp,'deactivated Staff cannot use previous session');
 // Fresh staff for real deep-link UI; keep known AAL1 account.
 const browserStaff=await make('staff');
 const parts=(await token(owner)).split('.');parts[2]=(parts[2][0]==='A'?'B':'A')+parts[2].slice(1);
 assert.equal((await http(parts.join('.'),'rpc/my_role',{})).status,401);pass('tampered JWT rejected before role evaluation');
 const scope=ok(await owner.rpc('coo_mfg_snapshot'));assert.equal(scope.can_write,true);pass('Manufacturing route policy remains compatible');
 await require('./browser.cjs').run({url,key,seed,secret,freshCode,staff:browserStaff,pass});
 console.log('Auth + protected routes acceptance: '+n+' checks');
}
run().catch(e=>{console.error('FAIL:',e.message);process.exitCode=1});
