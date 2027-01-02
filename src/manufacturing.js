/* MFG-01: COO manufacturing module. Server-authoritative, no local/offline writes. */
(() => {
  "use strict";
  if (DEMO || CFG.MANUFACTURING_ENABLED !== true) return;
  const label = (en,bn) => bi(bn,en);
  const keys = ["factories","lines","warehouses","materials","boms","orders","consumption","wastage","costing"];
  const empty = () => Object.fromEntries(keys.map(k=>[k,[]]));
  let db=empty(), revision=null, canWrite=false, canManage=false, owner=null;
  const identity = () => {
    if (!S.me?.id || S.viewAs || !sb) throw Error("Manufacturing requires an authenticated COO session.");
    return S.me.id;
  };
  async function rpc(name,args={}) {
    const uid=identity();
    const {data: session,error: sessionError}=await sb.auth.getSession();
    if(sessionError || session?.session?.user?.id!==uid || identity()!==uid) throw Error("Session changed. Sign in again.");
    const {data,error}=await sb.rpc(name,args);
    if(identity()!==uid) throw Error("Session changed. Sign in again.");
    if(error) {
      if(error.code==="PT409"||error.code==="40001") throw Error("Another user saved changes. Close this form, reload the page, and review before saving again.");
      if(error.code==="42501") throw Error("Manufacturing access denied. Ask the COO Admin to review your permission or MFA session.");
      throw Error(String(error.message||"Manufacturing request failed."));
    }
    return data;
  }
  function accept(snapshot,uid) {
    if(!snapshot || !Number.isSafeInteger(snapshot.revision) || snapshot.revision<0 || typeof snapshot.can_write!=="boolean" || keys.some(k=>!Array.isArray(snapshot.data?.[k]))) throw Error("Manufacturing returned an invalid response.");
    if(identity()!==uid) throw Error("Session changed. Sign in again.");
    db=snapshot.data; revision=snapshot.revision; canWrite=snapshot.can_write; canManage=snapshot.can_manage_access===true; owner=uid;
  }
  function clear() { db=empty(); revision=null; canWrite=false; canManage=false; owner=null; }
  const get=(t,id,d=db)=>d[t].find(r=>r.id===id);
  const opts=(t,d=db)=>d[t].map(r=>[r.id,r.id+" · "+(r.name||(t==="boms"?name("lines",r.line)+" v"+r.version:t==="orders"?name("lines",orderLine(r))+" / "+r.status:t==="consumption"?r.order+" / "+name("materials",r.material):r.id))]);
  const name=(t,id)=>get(t,id)?.name||id;
  const n=v=>Number(v);
  const fmt=v=>money(v);
  const amt=v=>{
    if(typeof v==="string"&&/^\d+\.\d{2}$/.test(v)){
      const [whole,frac]=v.split(".");
      return "৳ "+BigInt(whole).toLocaleString("en-IN")+(frac==="00"?"":"."+frac.replace(/0$/,""));
    }
    return "৳ "+money(v);
  };
  const sumCost=orders=>{
    const cents=orders.reduce((s,o)=>s+BigInt(costs(o).total.replace(".","")),0n);
    return String(cents/100n)+"."+String(cents%100n).padStart(2,"0");
  };
  const val=(r,k)=>esc(r[k]);
  const qty=(v,u)=>fmt(v)+" "+esc(u||"");
  const balance=(id,d=db)=>n(get("materials",id,d)?.opening||0)-d.consumption.filter(c=>c.material===id).reduce((s,c)=>s+n(c.qty),0);
  const orderLine=(o,d=db)=>get("boms",o.bom,d)?.line;
  const costs=(o,d=db)=>{
    const value=get("costing",o.id,d);
    if(!value)throw Error("Missing authoritative cost summary.");
    return value;
  };
  const readOnly=()=>!canWrite||owner!==S.me?.id||!!S.viewAs;
  const status=v=>'<span class="mf-status '+(v==="Completed"||v==="Active"||v==="Released"?"good":v==="Draft"||v==="Inactive"?"neutral":"wait")+'">'+esc(v)+'</span>';
  const pages=[
    ["mfgdash","Manufacturing Dashboard","ম্যানুফ্যাকচারিং ড্যাশবোর্ড","chart"],
    ["mfgfact","Factories","কারখানা","bank"],
    ["mfglines","Production Lines","প্রোডাকশন লাইন","sliders"],
    ["mfgcoil","Mosquito Coil","মশার কয়েল","ivbox"],
    ["mfgpowder","Washing Powder","ওয়াশিং পাউডার","ivbox"],
    ["mfgraw","Raw Materials","কাঁচামাল","list"],
    ["mfgwh","Warehouses","গুদাম","ivbox"],
    ["mfgbom","BOM","বিওএম","book"],
    ["mfgorders","Production Orders","প্রোডাকশন অর্ডার","flag"],
    ["mfgconsume","Consumption","কাঁচামাল ব্যবহার","ledger"],
    ["mfgwaste","Wastage","অপচয়","pulse"],
    ["mfgcost","Costing","উৎপাদন ব্যয়","coins"]
  ];
  const link=(key,text,cls="btn sm")=>'<a class="'+cls+'" href="#/'+key+'">'+esc(text)+'</a>';
  const desc={
    factories:["Factory","Define physical production sites.",["id","name","location","status"],["Factory ID","Factory name","Location","Status"]],
    lines:["Production line","Manage the production lines within a shared factory.",["id","name","factory","product","capacity","status"],["Line ID","Line name","Factory","Product","Daily capacity","Status"]],
    warehouses:["Warehouse","Manage raw-material and finished-goods storage locations.",["id","name","factory","type","status"],["Warehouse ID","Warehouse name","Factory","Type","Status"]],
    materials:["Raw material","Opening stock less recorded consumption. Issue rates are retained for actual costing.",["id","name","warehouse","uom","opening","rate","reorder"],["Material ID","Material name","Warehouse","Unit","Opening qty","Rate (৳)","Reorder level"]],
    boms:["BOM version","Released BOM versions are immutable after an order references them.",["id","line","version","output","uom","status"],["BOM ID","Production line","Version","Standard output","Output unit","Status"]],
    orders:["Production order","Create, release, consume, record output and calculate actual cost.",["id","bom","date","planned","actual","labor","overhead","status"],["Order ID","BOM version","Order date","Planned output","Actual good output","Labor (৳)","Overhead (৳)","Status"]],
    consumption:["Consumption","Record raw material issued to a released or in-progress production order.",["id","order","material","qty","rate"],["Entry ID","Production order","Raw material","Issued quantity","Rate (৳)"]],
    wastage:["Wastage","Wastage is a subset of material already issued; it does not deduct stock twice.",["id","consumption","qty","reason"],["Wastage ID","Consumption entry","Waste quantity","Reason"]]
  };
  const table=(headers,rows)=>'<div class="tw cards mf-table"><table><thead><tr>'+headers.map(h=>'<th>'+esc(h)+'</th>').join("")+'</tr></thead><tbody>'+ (rows.length?rows.map(c=>'<tr>'+c.map((x,i)=>'<td data-l="'+esc(headers[i])+'"><span class="mf-cell">'+x+'</span></td>').join("")+'</tr>').join(""):'<tr><td colspan="'+headers.length+'" class="mut">No matching records.</td></tr>')+'</tbody></table></div>';
  const cells=(t,r)=>{
    if(t==="factories") return [val(r,"id"),"<b>"+val(r,"name")+"</b>",val(r,"location"),status(r.status)];
    if(t==="lines") return [val(r,"id"),"<b>"+val(r,"name")+"</b>",esc(name("factories",r.factory)),val(r,"product"),fmt(r.capacity),status(r.status)];
    if(t==="warehouses")return [val(r,"id"),"<b>"+val(r,"name")+"</b>",esc(name("factories",r.factory)),val(r,"type"),status(r.status)];
    if(t==="materials")return [val(r,"id"),"<b>"+val(r,"name")+"</b>",esc(name("warehouses",r.warehouse)),qty(balance(r.id),r.uom),amt(r.rate),qty(r.reorder,r.uom),status(balance(r.id)<=r.reorder?"Low stock":"Available")];
    if(t==="boms")return [val(r,"id"),esc(name("lines",r.line)),val(r,"version"),qty(r.output,r.uom),r.components.map(c=>esc(name("materials",c.material))+" · "+qty(c.qty,get("materials",c.material)?.uom)).join("<br>"),status(r.status)];
    if(t==="orders"){const b=get("boms",r.bom);return [val(r,"id"),esc(name("lines",b?.line)),val(r,"bom"),val(r,"date"),qty(r.planned,b?.uom),qty(r.actual,b?.uom),status(r.status)];}
    if(t==="consumption")return [val(r,"id"),val(r,"order"),esc(name("materials",r.material)),qty(r.qty,get("materials",r.material)?.uom),amt(r.rate),amt(n(r.qty)*n(r.rate))];
    return [val(r,"id"),esc(get("consumption",r.consumption)?.order),esc(name("materials",get("consumption",r.consumption)?.material)),qty(r.qty,get("materials",get("consumption",r.consumption)?.material)?.uom),val(r,"reason")];
  };
  const headers={factories:["ID","Factory","Location","Status"],lines:["ID","Line","Factory","Product","Capacity","Status"],warehouses:["ID","Warehouse","Factory","Type","Status"],materials:["ID","Material","Warehouse","Available","Rate / unit","Reorder","Stock status"],boms:["BOM ID","Line","Version","Output","Components / batch","Status"],orders:["Order ID","Line","BOM version","Date","Planned","Good output","Status"],consumption:["Entry ID","Order","Material","Issued","Rate / unit","Value"],wastage:["Entry ID","Order","Material","Wasted","Reason"]};
  const numberFields=new Set(["capacity","opening","rate","reorder","output","planned","actual","labor","overhead","qty"]);
  function choices(t,k){
    if(k==="status")return (t==="orders"?["Draft","Released","In progress","Completed"]:t==="boms"?["Draft","Released"]:["Active","Inactive"]).map(v=>[v,v]);
    if(k==="factory")return opts("factories");
    if(k==="line")return opts("lines");
    if(k==="warehouse")return opts("warehouses").filter(([id])=>get("warehouses",id).type==="Raw material");
    if(k==="bom")return opts("boms").filter(([id])=>get("boms",id).status==="Released");
    if(k==="order")return opts("orders").filter(([id])=>["Released","In progress"].includes(get("orders",id).status));
    if(k==="material")return opts("materials");
    if(k==="consumption")return opts("consumption").filter(([id])=>["Released","In progress"].includes(get("orders",get("consumption",id).order)?.status));
    if(k==="product")return ["Mosquito Coil","Washing Powder","Other"].map(x=>[x,x]);
    if(k==="type")return ["Raw material","Finished goods"].map(x=>[x,x]);
    if(k==="uom")return ["kg","pcs","litre","pack","box"].map(x=>[x,x]);
    return null;
  }
  const select=(k,os,v,required=true)=>'<select class="in" name="'+esc(k)+'" '+(required?"required":"")+'><option value="">Select…</option>'+os.map(([id,l])=>'<option value="'+esc(id)+'" '+(id===v?"selected":"")+'>'+esc(l)+'</option>').join("")+'</select>';
  function locked(t,id){const old=get(t,id);return !!old&&((t==="boms"&&db.orders.some(o=>o.bom===id))||(t==="orders"&&old.status==="Completed")||(t==="consumption"&&get("orders",old.order)?.status==="Completed")||(t==="wastage"&&get("orders",get("consumption",old.consumption)?.order)?.status==="Completed"));}
  function edit(t,id,refresh,defaults={}){
    if(readOnly())return;
    const old=id?get(t,id):null, d=desc[t], openedRevision=revision, openedOwner=owner, openedRoute=ROUTE_TOK, r=old||{status:t==="orders"||t==="boms"?"Draft":"Active",date:today(),actual:0,labor:0,overhead:0,...defaults};
    if(old && ((t==="boms"&&db.orders.some(o=>o.bom===id))||(t==="orders"&&old.status==="Completed")||(t==="consumption"&&get("orders",old.order)?.status==="Completed")||(t==="wastage"&&get("orders",get("consumption",old.consumption)?.order)?.status==="Completed")))return toast("Completed or referenced record is locked. Create a new version/order.","info");
    const field=(k,l)=>{
      const os=choices(t,k);let x;
      if(os){
        const lockedReference=old&&((t==="consumption"&&["order","material"].includes(k))||(t==="wastage"&&k==="consumption"));
        let eligible=os;
        if(t==="orders"&&k==="status") eligible=os.filter(([v])=>(!old?["Draft","Released"]:old.status==="Draft"?["Draft","Released"]:old.status==="Released"?["Released","In progress","Completed"]:["In progress","Completed"]).includes(v));
        if(lockedReference&&!eligible.some(([v])=>v===r[k])) eligible=[[r[k],r[k]],...eligible];
        x=select(k,eligible,r[k]);
        if(lockedReference)x=x.replace('<select ','<select disabled ');
      }
      else x='<input class="in" name="'+k+'" '+((k==="id"&&old)||(t==="consumption"&&k==="rate")?"readonly ":"")+'required '+(numberFields.has(k)?'type="number" step="any" min="0"':k==="date"?'type="date"':'maxlength="100"')+' value="'+esc(r[k]??"")+'">';
      return '<label class="mf-field"><span>'+esc(l)+'</span>'+x+'</label>';
    };
    const comp=(c={})=>'<div class="mf-comp">'+select("component",opts("materials"),c.material)+'<input aria-label="Component quantity" class="in" name="componentQty" type="number" min="0.0001" step="any" required placeholder="Quantity" value="'+esc(c.qty??"")+'"><button type="button" class="btn sm" data-remove aria-label="Remove component">×</button></div>';
    modal('<h2>'+esc((old?"Edit ":"Add ")+d[0])+'</h2><form id="mf-form"><div class="mf-form">'+d[2].map((k,i)=>field(k,d[3][i])).join("")+'</div>'+(t==="boms"?'<h3 class="mf-form-title">Raw material components / standard batch</h3><div id="mf-comps">'+(r.components||[{}]).map(comp).join("")+'</div><button type="button" class="btn sm" id="mf-comp-add">+ Add component</button>':"")+'<p id="mf-error" class="rd" role="alert"></p></form><div class="modal-actions"><button class="btn" id="mf-cancel">Cancel</button><button class="btn pri" id="mf-save" data-role="save">Save</button></div>',(root,close)=>{
      const form=$("#mf-form",root), err=$("#mf-error",root);
      $("#mf-cancel",root).onclick=close;
      if(t==="boms"){
        $("#mf-comp-add",root).onclick=()=>$("#mf-comps",root).insertAdjacentHTML("beforeend",comp());
        $("#mf-comps",root).onclick=e=>{if(e.target.closest("[data-remove]"))e.target.closest(".mf-comp").remove();};
      }
      if(t==="consumption"){
        const order=form.elements.order, material=form.elements.material, rate=form.elements.rate;
        const update=()=>{const b=get("boms",get("orders",order.value)?.bom);const current=material.value;material.innerHTML='<option value="">Select…</option>'+opts("materials").filter(([id])=>b?.components.some(c=>c.material===id)).map(([id,l])=>'<option value="'+esc(id)+'">'+esc(l)+'</option>').join("");material.value=current;};
        if(!old){order.onchange=update;material.onchange=()=>{rate.value=get("materials",material.value)?.rate??"";};update();}
      }
      let busy=false;
      const save=async()=>{
        if(busy||!form.reportValidity())return;
        if(readOnly()||openedOwner!==owner||openedRoute!==ROUTE_TOK){err.textContent="Session or page changed. Reopen the form.";return;}
        busy=true;const btn=$("#mf-save",root), cancel=$("#mf-cancel",root);btn.disabled=true;cancel.disabled=true;
        try{
          const row={};for(const k of d[2])row[k]=numberFields.has(k)?n(form.elements[k].value):form.elements[k].value.trim();
          if(!/^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/.test(row.id))throw Error("ID must be 1–40 letters, digits, dots, underscores or hyphens.");
          if(d[2].some(k=>typeof row[k]==="string"&&!row[k]))throw Error("All fields are required");
          if(!old&&get(t,row.id))throw Error("Duplicate ID");
          if(t==="boms")row.components=$$(".mf-comp",form).map(el=>({material:$('[name="component"]',el).value,qty:n($('[name="componentQty"]',el).value)}));
          if(t==="wastage"&&!old&&get("orders",get("consumption",row.consumption)?.order)?.status==="Completed")throw Error("Completed order is locked");
          if(t==="orders"&&old&&db.consumption.some(c=>c.order===id)&&(row.bom!==old.bom||row.status==="Draft"))throw Error("An order with material issues cannot change BOM or return to draft");
          const snapshot=await rpc("coo_mfg_save",{p_kind:t,p_row:row,p_expected_revision:openedRevision,p_is_edit:!!old});
          if(openedRoute!==ROUTE_TOK||openedOwner!==S.me?.id||S.viewAs){clear();return;}
          accept(snapshot,openedOwner);
          close();toast("Manufacturing record saved");refresh();
        }catch(e){err.textContent=e.message;}
        finally{busy=false;btn.disabled=false;cancel.disabled=false;}
      };
      $("#mf-save",root).onclick=save;form.onsubmit=e=>{e.preventDefault();save();};
    });
  }
  function banner(){return '<div class="mf-banner"><span>'+ico("shield")+' <b>COO Manufacturing</b></span><span>Online database · No Tally posting</span></div>';}
  function header(v,title,extra=""){v.innerHTML=banner()+head(title,extra);}
  function list(v,t,{line=null}={}){
    const d=desc[t],button=readOnly()?"":'<button class="btn pri" id="mf-add">'+ico("plus")+' Add '+esc(d[0])+'</button>';
    header(v,esc(ROUTES[CUR].t),button);
    v.insertAdjacentHTML("beforeend",'<div class="card mf-list"><div class="mf-list-top"><div><h3>'+esc(d[0])+' register</h3><p class="mut">'+esc(d[1])+'</p></div><div class="mf-filter"><input class="in" id="mf-search" placeholder="Search records…" aria-label="Search records"><select class="in" id="mf-filter" aria-label="Filter records"><option value="">All records</option></select></div></div><div id="mf-results"></div></div>');
    const filter=$("#mf-filter",v), search=$("#mf-search",v), result=$("#mf-results",v);
    const lineFor=r=>t==="lines"?r.id:t==="boms"?r.line:t==="orders"?orderLine(r):null;
    const groupFor=r=>r.status||r.type||(t==="materials"?name("warehouses",r.warehouse):t==="consumption"?r.order:t==="wastage"?get("consumption",r.consumption)?.order:"");
    function draw(){
      const rows=db[t].filter(r=>!line||lineFor(r)===line), sel=filter.value;
      filter.innerHTML='<option value="">All records</option>'+[...new Set(rows.map(groupFor).filter(Boolean))].map(x=>'<option value="'+esc(x)+'">'+esc(x)+'</option>').join("");filter.value=sel;
      const q=search.value.trim().toLowerCase(), shown=rows.filter(r=>(!sel||groupFor(r)===sel)&&(!q||[JSON.stringify(r),...cells(t,r)].join(" ").toLowerCase().includes(q)));
      result.innerHTML='<div class="mut sm mf-count">'+shown.length+' of '+rows.length+' records</div>'+table([...headers[t],...(readOnly()?[]:["Actions"])],shown.map(r=>[...cells(t,r),...(readOnly()?[]:[locked(t,r.id)?'<span class="mut xs">Locked</span>':'<button class="btn sm" data-edit="'+esc(r.id)+'">Edit</button>'])]));
    }
    search.oninput=draw;filter.onchange=draw;
    result.onclick=e=>{const b=e.target.closest("[data-edit]");if(b)edit(t,b.dataset.edit,draw);};
    $("#mf-add",v)?.addEventListener("click",()=>edit(t,null,draw,line?{line}:{}));draw();
  }
  const stat=(title,value,detail,ic)=>'<div class="card mf-stat"><div class="mf-stat-icon">'+ico(ic)+'</div><div class="mut">'+esc(title)+'</div><strong>'+esc(value)+'</strong><small class="mut">'+esc(detail)+'</small></div>';
  function accessDialog(){
    if(!canManage||owner!==S.me?.id||S.viewAs)return;
    const openedOwner=owner, openedRoute=ROUTE_TOK;
    modal('<h2>Manufacturing staff access</h2><p class="mut">Only active named Staff accounts. Admin/Boss MFA and server permissions still apply.</p><div id="mf-access-list">Loading…</div><p id="mf-access-error" role="alert" class="rd"></p><div class="modal-actions"><button class="btn" id="mf-access-close">Close</button></div>',async(root,close)=>{
      $("#mf-access-close",root).onclick=close;
      const list=$("#mf-access-list",root), err=$("#mf-access-error",root);
      try{
        const rows=await rpc("coo_mfg_staff_access");
        if(openedOwner!==S.me?.id||openedRoute!==ROUTE_TOK||!list.isConnected)return;
        list.innerHTML=table(["Staff","Permission","Action"],rows.map((r,i)=>[
          "<b>"+esc(r.name)+"</b><br>"+esc(r.email),
          '<select class="in" aria-label="Manufacturing permission" data-access-select="'+i+'"><option value="none" '+(!r.can_read?"selected":"")+'>No access</option><option value="read" '+(r.can_read&&!r.can_write?"selected":"")+'>Read only</option><option value="write" '+(r.can_write?"selected":"")+'>Read &amp; write</option></select>',
          '<button class="btn sm pri" data-access-save="'+i+'">Save</button>'
        ]));
        list.onclick=async e=>{
          const btn=e.target.closest("[data-access-save]");if(!btn||btn.disabled)return;
          if(openedOwner!==S.me?.id||openedRoute!==ROUTE_TOK||S.viewAs)return;
          const i=Number(btn.dataset.accessSave), mode=$('[data-access-select="'+i+'"]',list).value;
          btn.disabled=true;err.textContent="";
          try{await rpc("coo_mfg_set_staff_access",{p_user_id:rows[i].id,p_read:mode!=="none",p_write:mode==="write"});toast("Manufacturing permission saved");}
          catch(ex){err.textContent=ex.message;}
          finally{btn.disabled=false;}
        };
      }catch(e){list.textContent="Cannot load staff access.";err.textContent=e.message;}
    });
  }
  function dashboard(v,product){
    const lines=db.lines.filter(l=>!product||l.product===product), lineIds=new Set(lines.map(l=>l.id)),
      orders=db.orders.filter(o=>lineIds.has(orderLine(o))), total=sumCost(orders);
    header(v,product?esc(product):label("Manufacturing Dashboard","ম্যানুফ্যাকচারিং ড্যাশবোর্ড"),link("mfgorders","Production orders","btn pri")+(canManage?'<button class="btn" id="mf-access">Staff access</button>':""));
    v.insertAdjacentHTML("beforeend",'<div class="mf-stats">'+stat("Active factories",String(db.factories.filter(x=>x.status==="Active").length),"Physical manufacturing site","bank")+stat("Production lines",String(lines.length),"Separate BOM and output","sliders")+stat("Open orders",String(orders.filter(o=>o.status!=="Completed").length),orders.filter(o=>o.status==="Completed").length+" completed","flag")+stat("Actual production cost",amt(total),"Material + labor + overhead","coins")+'</div><div class="card mf-workflow"><h3>Production workflow</h3><div class="mf-flow">'+[["mfgraw","01","Raw materials"],["mfgbom","02","BOM"],["mfgorders","03","Production order"],["mfgconsume","04","Consumption"],["mfgwaste","05","Wastage"],["mfgcost","06","Costing"]].map(([k,i,t])=>'<a href="#/'+k+'"><span>'+i+'</span><b>'+t+'</b><span class="mf-arrow">›</span></a>').join("")+'</div></div><div class="mf-line-grid">'+lines.map(l=>{const os=orders.filter(o=>orderLine(o)===l.id), done=os.filter(o=>o.status==="Completed").length, b=db.boms.filter(b=>b.line===l.id), u=b[0]?.uom||"";const planned=os.reduce((s,o)=>s+n(o.planned),0),actual=os.reduce((s,o)=>s+n(o.actual),0);return '<div class="card mf-line"><div class="mf-line-head"><div class="mf-stat-icon">'+ico("ivbox")+'</div><div><h3>'+esc(l.name)+'</h3><span class="mut">'+esc(name("factories",l.factory))+'</span></div>'+status(l.status)+'</div><div class="mf-line-metrics"><div><span class="mut">Planned output</span><b>'+qty(planned,u)+'</b></div><div><span class="mut">Actual output</span><b>'+qty(actual,u)+'</b></div><div><span class="mut">BOM versions</span><b>'+b.length+'</b></div></div><div class="mf-progress"><span style="width:'+Math.min(100,planned?actual/planned*100:0)+'%"></span></div><p class="mut sm">'+done+' / '+os.length+' orders completed</p>'+link(l.product==="Mosquito Coil"?"mfgcoil":l.product==="Washing Powder"?"mfgpowder":"mfglines","Open production line")+'</div>';}).join("")+'</div><div class="card"><div class="mf-list-top"><h3>Production order register</h3>'+link("mfgorders","View all orders")+'</div>'+table(headers.orders,orders.map(o=>cells("orders",o)))+'</div>');
    $('#mf-access',v)?.addEventListener('click',accessDialog);
  }
  function costing(v){
    header(v,label("Production Costing","উৎপাদন ব্যয়"));
    const options=(rows,all)=>'<option value="">'+all+'</option>'+rows.map(r=>'<option value="'+esc(r.id)+'">'+esc(r.name)+'</option>').join("");
    v.insertAdjacentHTML("beforeend",'<div class="card"><h3>Actual batch cost</h3><p class="mut">Wastage value is included in material cost, not charged twice. Unit cost uses actual good output.</p><div class="mf-filter"><input class="in" id="mf-cost-search" aria-label="Search order" placeholder="Search order…"><select class="in" id="mf-cost-filter" aria-label="Filter status"><option value="">All statuses</option><option>Completed</option><option>In progress</option><option>Released</option><option>Draft</option></select><select class="in" id="mf-cost-factory" aria-label="Factory">'+options(db.factories,"All factories")+'</select><select class="in" id="mf-cost-line" aria-label="Production line">'+options(db.lines,"All lines")+'</select><label>From <input class="in" type="date" id="mf-cost-from"></label><label>To <input class="in" type="date" id="mf-cost-to"></label></div><p class="rd" id="mf-cost-error" role="alert"></p><p id="mf-cost-total"></p><div id="mf-cost-results"></div></div>');
    const draw=()=>{
      const getField=k=>$("#mf-cost-"+k,v).value;
      const q=getField("search").toLowerCase(), f=getField("filter"), factory=getField("factory"), line=getField("line"), from=getField("from"), to=getField("to");
      const result=$("#mf-cost-results",v),total=$("#mf-cost-total",v),error=$("#mf-cost-error",v);
      if(from&&to&&from>to){error.textContent="Choose a valid date range.";result.replaceChildren();total.textContent="";return;}
      error.textContent="";
      const orders=db.orders.filter(o=>{const l=orderLine(o);return (!f||o.status===f)&&(!factory||get("lines",l)?.factory===factory)&&(!line||l===line)&&(!from||o.date>=from)&&(!to||o.date<=to)&&(!q||[o.id,o.bom,name("lines",l)].join(" ").toLowerCase().includes(q));});
      total.textContent="Selected orders: "+orders.length+" · Total authoritative cost: "+amt(sumCost(orders));
      result.innerHTML=table(["Order","Line","Material","Waste included","Labor","Overhead","Total cost","Good output","Unit cost"],orders.map(o=>{const c=costs(o);return [val(o,"id"),esc(name("lines",orderLine(o))),amt(c.material),amt(c.waste),amt(c.labor),amt(c.overhead),"<b>"+amt(c.total)+"</b>",qty(o.actual,get("boms",o.bom)?.uom),c.unit===null?"Pending output":amt(c.unit)];}));
    };
    $("#mf-cost-search",v).oninput=draw;
    for(const k of ["filter","factory","line","from","to"])$("#mf-cost-"+k,v).onchange=draw;
    draw();
  }
  const views={mfgdash:v=>dashboard(v),mfgfact:v=>list(v,"factories"),mfglines:v=>list(v,"lines"),mfgcoil:v=>dashboard(v,"Mosquito Coil"),mfgpowder:v=>dashboard(v,"Washing Powder"),mfgraw:v=>list(v,"materials"),mfgwh:v=>list(v,"warehouses"),mfgbom:v=>list(v,"boms"),mfgorders:v=>list(v,"orders"),mfgconsume:v=>list(v,"consumption"),mfgwaste:v=>list(v,"wastage"),mfgcost:costing};
  async function loadView(key,v) {
    const tok=ROUTE_TOK, uid=identity();
    clear();
    try{
      const snapshot=await rpc("coo_mfg_snapshot");
      if(tok!==ROUTE_TOK||uid!==S.me?.id||S.viewAs||!v.isConnected)return;
      accept(snapshot,uid);
      views[key](v);
    }catch(e){
      if(tok!==ROUTE_TOK||!v.isConnected)return;
      clear();
      v.innerHTML=head(esc(ROUTES[key].t))+'<div class="card"><p class="rd" role="alert">'+esc(e.message)+'</p><button type="button" class="btn" id="mf-retry">Retry</button></div>';
      $("#mf-retry",v).onclick=()=>route();
    }
    return ()=>{ clear(); };
  }
  for(const [key,en,bn,ic] of pages){
    ROUTES[key]={get t(){return label(en,bn);},ic,roles:"asb",sec:"mfg",f:()=>v=>loadView(key,v)};
    WRITE_ROUTES[key]=()=>!!S.me?.id&&!S.viewAs&&["admin","staff","boss"].includes(S.me.role);
  }
  SECS.mfg="Manufacturing";
  PH_SEC.mfg=["ম্যানুফ্যাকচারিং","Manufacturing"];
  // Extend the native shell without touching the concurrently owned app.js.
  // The native More sheet already groups registered routes by section.
  const originalShell=shell;
  shell=function(){
    clear();originalShell();
    const nav=$(".side .nav"), visible=pages.map(p=>p[0]).filter(k=>allowed().includes(k));
    if(!nav||!visible.length)return;
    const lab=label("Manufacturing","ম্যানুফ্যাকচারিং");
    const group=document.createElement("div");
    group.className="ng";group.dataset.g="mfg";group.dataset.ks=visible.join(",");group.style.setProperty("--gc","#34d399");
    group.innerHTML='<button type="button" class="ng-h" aria-expanded="false" title="'+esc(lab)+'"><span class="gi">'+ico("ivbox")+'</span><span class="gl">'+esc(lab)+'</span><span class="gb badge" hidden></span><span class="chv">'+ico("chev")+'</span></button><div class="ng-b"><div class="ng-bi">'+visible.map(k=>'<a href="#/'+k+'" data-k="'+k+'" title="'+esc(ROUTES[k].t)+'">'+ico(ROUTES[k].ic)+'<span>'+esc(ROUTES[k].t)+'</span></a>').join("")+'</div></div>';
    const after=$('[data-g="inv"]',nav);
    if(after)after.after(group);else nav.append(group);
    const h=$(".ng-h",group);h.onclick=()=>{if(document.documentElement.dataset.side==="min")return sideFly(group,h);sideGroup(group.classList.contains("open")?null:"mfg");};
  };
  const originalTabActive=setTabActive;
  setTabActive=function(k){originalTabActive(k);if(ROUTES[k]?.sec==="mfg")$("#more")?.classList.add("on");};
})();
