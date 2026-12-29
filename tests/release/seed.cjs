const assert=require('node:assert/strict'), crypto=require('node:crypto'), fs=require('node:fs');
const {createClient}=require('@supabase/supabase-js');
const {API_URL,ANON_KEY,SERVICE_ROLE_KEY,REL_SEED}=process.env;
assert.match(API_URL,/^http:\/\/(localhost|127\.0\.0\.1):54321$/);
const client=k=>createClient(API_URL,k,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
const service=client(SERVICE_ROLE_KEY);
(async()=>{
 const password=crypto.randomBytes(24).toString('base64url')+'Aa1!';
 const ids=[];
 for(let i=0;i<8;i++){
   const email=i===0?'owner@example.test':'locked-'+i+'@example.test';
   const r=await service.auth.admin.createUser({email,password,email_confirm:true,user_metadata:{name:i===0?'Synthetic COO Owner':'Synthetic Locked '+i}});
   if(r.error) throw Error(r.error.message);
   ids.push(r.data.user.id);
 }
 fs.writeFileSync(REL_SEED,JSON.stringify({ids,password,email:'owner@example.test'}),{mode:0o600});
 console.log('Created eight real GoTrue synthetic Auth identities');
})().catch(e=>{console.error(e.message);process.exitCode=1});
