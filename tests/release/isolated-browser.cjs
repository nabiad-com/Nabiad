// Test-only network guard: browsers cannot reach a remote server.
const {chromium}=require('playwright');const launch=chromium.launch.bind(chromium);
chromium.launch=async(...args)=>{const b=await launch(...args);const nc=b.newContext.bind(b);b.newContext=async(...a)=>{const c=await nc(...a);await c.route('**/*',r=>{const u=new URL(r.request().url());return ['127.0.0.1','localhost'].includes(u.hostname)||u.protocol==='data:'?r.continue():r.abort()});return c};return b};
