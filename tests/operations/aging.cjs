const assert=require('node:assert/strict');
const {validate,summarize}=require('../../src/receivable-aging.js');
const fixture={version:1,company:'Synthetic COO company',currency:'BDT',source:'independent-coo-tally',basis:'bill-wise-outstanding',complete:true,reference:'SYNTHETIC CI ONLY',asOf:'2027-01-02',reconciledNetCents:9500,bills:[0,30,31,60,61,90,91,100].map((days,i)=>({id:'B'+i,partyId:i<4?'A':'B',partyName:i<4?'Sample A':'Sample B',date:new Date(Date.UTC(2027,0,2)-86400000*days).toISOString().slice(0,10),outstandingCents:1250})),credits:[{id:'C1',partyId:'A',partyName:'Sample A',date:'2026-12-31',outstandingCents:500}]};
const s=validate(fixture,fixture.company), all=summarize(s);
assert.deepEqual(all.buckets.map(b=>[b.count,b.cents]),[[2,2500],[2,2500],[2,2500],[2,2500]]);
assert.equal(all.net,9500);assert.equal(all.credit,500);assert.equal(summarize(s,'A').net,4500);
console.log('PASS invoice boundaries 0/30/31/60/61/90/91; split credits and party totals');
for(const [name,change] of Object.entries({
  company:x=>x.company='Other', incomplete:x=>x.complete=false, currency:x=>x.currency='USD',
  mismatch:x=>x.reconciledNetCents++, duplicate:x=>x.credits[0].id=x.bills[0].id,
  invalidDate:x=>x.bills[0].date='2026-02-30', future:x=>x.bills[0].date='2027-01-03',
  negative:x=>x.bills[0].outstandingCents=-1, fractional:x=>x.bills[0].outstandingCents=1.1,
  inconsistentParty:x=>x.bills[0].partyName='Conflicting name', unsafe:x=>x.bills[0].outstandingCents=Number.MAX_SAFE_INTEGER+1
})){const x=structuredClone(fixture);change(x);assert.throws(()=>validate(x,fixture.company));console.log('PASS reject '+name);}
module.exports=fixture;
