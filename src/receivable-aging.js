/* COO receivable aging: read-only, in-memory bill-wise snapshot. No network or persistence. */
(() => {
  "use strict";
  const BANDS = ["0–30", "31–60", "61–90", "91+"];
  const reject = () => { throw Error("Invalid or unreconciled COO bill-wise snapshot."); };
  const date = s => {
    if (typeof s !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(s)) reject();
    const t = Date.parse(s + "T00:00:00Z");
    if (!Number.isFinite(t) || new Date(t).toISOString().slice(0,10) !== s) reject();
    return t;
  };
  const str = x => typeof x === "string" && x.trim() === x && x.length > 0 && x.length <= 180 && !/[\u0000-\u001f\u007f]/.test(x);
  const cents = x => Number.isSafeInteger(x) && x >= 0;
  const add = (a,b) => { const n=a+b; if (!Number.isSafeInteger(n)) reject(); return n; };
  function validate(s, expectedCompany) {
    if (!s || s.version !== 1 || !str(expectedCompany) || s.company !== expectedCompany || s.currency !== "BDT" ||
      s.source !== "independent-coo-tally" || s.basis !== "bill-wise-outstanding" ||
      s.complete !== true || !str(s.reference) || !Number.isSafeInteger(s.reconciledNetCents) ||
      !Array.isArray(s.bills) || !Array.isArray(s.credits) || s.bills.length+s.credits.length > 25000) reject();
    const cutoff=date(s.asOf), keys=new Set(), parties=new Map();
    let net=0;
    function row(r, credit) {
      if (!r || !str(r.id) || !str(r.partyId) || !str(r.partyName) || !cents(r.outstandingCents) || r.outstandingCents===0 ||
          date(r.date)>cutoff || keys.has(r.id)) reject();
      if (parties.has(r.partyId) && parties.get(r.partyId)!==r.partyName) reject();
      parties.set(r.partyId,r.partyName);keys.add(r.id);
      net=add(net,credit?-r.outstandingCents:r.outstandingCents);
      return {id:r.id,partyId:r.partyId,partyName:r.partyName,date:r.date,outstandingCents:r.outstandingCents,
        days:(cutoff-date(r.date))/86400000,credit};
    }
    const rows=[...s.bills.map(r=>row(r,false)),...s.credits.map(r=>row(r,true))];
    if (net!==s.reconciledNetCents) reject();
    return {company:s.company,asOf:s.asOf,reference:s.reference,rows,parties,net};
  }
  function summarize(snapshot,party="") {
    const rows=snapshot.rows.filter(r=>!party||r.partyId===party);
    const buckets=BANDS.map(band=>({band,count:0,cents:0}));
    let credit=0,debit=0;
    for(const r of rows) {
      if(r.credit){credit=add(credit,r.outstandingCents);continue;}
      const b=buckets[r.days<=30?0:r.days<=60?1:r.days<=90?2:3];
      b.count++;b.cents=add(b.cents,r.outstandingCents);debit=add(debit,r.outstandingCents);
    }
    return {rows,buckets,debit,credit,net:add(debit,-credit)};
  }
  if(typeof module==="object"&&module.exports){module.exports={validate,summarize};return;}
  if(DEMO) return;
  const permitted=()=>!!S.me?.id&&S.me.role==="admin"&&!S.viewAs;
  const amount=n=>{const v=BigInt(n),a=v<0n?-v:v;return (v<0n?"−":"")+"৳ "+(a/100n).toLocaleString("en-IN")+"."+String(a%100n).padStart(2,"0");};
  const table=(headers,rows)=>'<div class="tw cards"><table><thead><tr>'+headers.map(h=>'<th>'+esc(h)+'</th>').join("")+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map((x,i)=>'<td data-l="'+esc(headers[i])+'">'+esc(x)+'</td>').join("")+'</tr>').join("")+'</tbody></table></div>';
  function view(v){
    if(!permitted())throw Error("COO Admin access required.");
    const uid=S.me.id,token=ROUTE_TOK;
    let snapshot=null, generation=0, alive=true;
    const current=()=>alive&&permitted()&&S.me.id===uid&&ROUTE_TOK===token&&v.isConnected;
    v.innerHTML=head(bi("পাওনার বয়স","Receivable Aging"))+'<div class="card"><h3>Independent COO Tally · bill-wise report</h3><p class="mut">Load an Accounts-reconciled JSON snapshot for one exact reporting date. The voucher mirror does not contain bill allocations. This file is read locally only; its source identity must be verified by Accounts. No data is transmitted or saved.</p><label>Accounts-approved independent company <input id="ra-company" class="in" type="text" maxlength="180" autocomplete="off"></label><label>Local snapshot <input id="ra-file" class="in" type="file" accept=".json,application/json"></label> <button id="ra-clear" class="btn">Clear</button><p id="ra-error" class="rd" role="alert"></p><p id="ra-info" class="mut" aria-live="polite">No verified bill-wise snapshot loaded. Aging unavailable.</p><label>Party <select class="in" id="ra-party" disabled><option value="">All parties</option></select></label></div><div id="ra-results"></div>';
    const company=$("#ra-company",v),file=$("#ra-file",v),party=$("#ra-party",v),err=$("#ra-error",v),info=$("#ra-info",v),out=$("#ra-results",v);
    function clear(){snapshot=null;generation++;file.value="";party.replaceChildren(new Option("All parties",""));party.disabled=true;out.replaceChildren();info.textContent="No verified bill-wise snapshot loaded. Aging unavailable.";}
    function draw(){
      if(!current()||!snapshot){out.replaceChildren();return;}
      const r=summarize(snapshot,party.value);
      out.innerHTML='<section class="card"><h3>Invoice age as of '+esc(snapshot.asOf)+'</h3><p class="mut">Invoice age, not days overdue. Unallocated credits are shown separately.</p>'+
        table(["Age (days)","Open bills","Outstanding"],r.buckets.map(b=>[b.band,b.count,amount(b.cents)]))+
        '<p><b id="ra-debit">Total debit: '+esc(amount(r.debit))+'</b></p><p><b id="ra-credit">Unallocated credit: '+esc(amount(r.credit))+'</b></p><p><b id="ra-net">Net receivable: '+esc(amount(r.net))+'</b></p></section>'+
        '<section class="card"><h3>Bill-wise outstanding</h3>'+table(["Bill / credit","Party","Date","Age","Outstanding"],r.rows.map(x=>[x.id,x.partyName,x.date,x.credit?"Credit":x.days+" days",amount(x.credit?-x.outstandingCents:x.outstandingCents)]))+'</section>';
    }
    file.onchange=async()=>{
      const selected=file.files[0];clear();err.textContent="";
      if(!selected)return;
      const g=generation;
      try{
        if(selected.size>10*1024*1024)reject();
        const s=validate(JSON.parse(await selected.text()),company.value);
        if(!current()||g!==generation)return;
        snapshot=s;for(const [id,name] of s.parties)party.add(new Option(name,id));
        party.disabled=false;info.textContent="Locally reconciled: "+s.company+" · "+s.asOf+" · "+s.reference;draw();
      } catch { if(current()&&g===generation){clear();err.textContent="Snapshot rejected. Verify the independent company, complete bill-wise rows and reconciliation total.";} }
    };
    $("#ra-clear",v).onclick=()=>{clear();err.textContent="";};
    company.oninput=()=>{clear();err.textContent="";};
    party.onchange=draw;
    return ()=>{alive=false;company.value="";clear();err.textContent="";};
  }
  ROUTES.receivableaging={get t(){return bi("পাওনার বয়স","Receivable Aging");},ic:"ledger",roles:"a",sec:"more",f:()=>view};
  WRITE_ROUTES.receivableaging=permitted;
})();
