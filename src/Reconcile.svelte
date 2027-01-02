<script lang="ts">
 import NataState from './NataState.svelte';
 import {untrack} from 'svelte';
 let {a,data,api,money,amountsHidden=false,load,notify}:Record<string,any>=$props();
 let expanded=$state(false),busy=$state(false),error=$state(''),rev=$state(0);
 const measures=$derived(a.kind==='credit'?['outstanding','statement','available']:a.kind==='investment'?['market_value','units']:['posted','available']);
 const report:any=$derived(expanded&&api('reconciliation/'+encodeURIComponent(a.id)+'?v='+rev));
 let day=$state(untrack(()=>data.today)),time=$state('23:59:59'),measure=$state(untrack(()=>measures[0])),source=$state('manual'),observed=$state(''),verified=$state(false),pendingNote=$state(''),ref=$state(''),supersedes=$state('');
 let action=$state('record'),reason=$state(''),evidence=$state(''),confirmed=$state(false),kind=$state('expense'),date=$state(untrack(()=>data.today)),amount=$state(''),category=$state(''),other=$state(''),journal=$state<any>(null),searchDay=$state(untrack(()=>data.today));
 const entries=$derived(expanded&&action!=='record'?api('transactions?'+new URLSearchParams({account:a.id,from:searchDay,to:searchDay})):Promise.resolve([]));
 const managed=$derived(action==='managed');
 function resetCorrection(){
  journal=null;confirmed=false;error=reason=evidence=amount=category=other='';
  kind='expense';date=data.today;
 }
 function eligible(j:any,history:any[]){
  if(history.some(c=>c.action==='reverse'&&[c.originalJournal,c.journal].includes(String(j.id))))return false;
  if(managed)return j.kind==='transfer'&&!!j.details.goal&&!j.details.reverses;
  return ['expense','refund','fee','tax','transfer'].includes(j.kind)&&!('claim' in j.details)&&!j.details.goal&&!j.details.reverses&&!j.details.slot&&!j.details.trade&&!j.details.action&&!j.details.receipt;
 }
 let observationRef=crypto.randomUUID(),correctionRef=crypto.randomUUID();
 const stamp=(v:string)=>v?new Date(v).toLocaleString('en-GB',{timeZone:'Asia/Jakarta'}):'None';
 function pick(j:any){
  journal=j;confirmed=false;error='';
  if(managed){date=data.today;return}
  if(j){kind=j.kind;date=j.day;amount=j.amount;category=j.category??'';other=j.details.to===a.id?j.details.from:j.details.to}
 }
 async function save(correct:boolean){
  error='';busy=true;
  try{
   if(correct){
    const body:any={ref:correctionRef,action,reason,evidence,verified:confirmed};
    if(action!=='record'){
     if(!journal)throw Error('Choose an original journal');
     Object.assign(body,{journal:String(journal.id),revision:journal.revision});
    }
    if(action==='reverse'||managed)body.date=date;
    else {
     const incoming=kind==='refund'||kind==='transfer'&&action==='revise'&&journal.details.to===a.id;
     body.transaction={...(action==='revise'?journal.details:{}),kind,date,amount,from:incoming?(kind==='transfer'?other:undefined):a.id,
      to:incoming?a.id:kind==='transfer'?other:undefined,category:kind==='transfer'?undefined:category};
    }
    if(managed){delete body.action;await api('reconciliation/managed-reversals',body)}
    else await api('reconciliation/corrections',body);
    correctionRef=crypto.randomUUID();resetCorrection();action='record';
   }else{
    await api('reconciliation',{ref:ref.trim()||observationRef,account:a.id,currency:'IDR',source,observedAt:day+'T'+(time.length===5?time+':00':time)+'+07:00',measure,observed:observed||null,verified,pendingNote,supersedes:supersedes||undefined});
    observationRef=crypto.randomUUID();verified=false;observed=ref=pendingNote=supersedes='';searchDay=day;
   }
   rev++;await load();notify(correct?'Correction recorded':'Observation saved');
  }catch(e){error=(e as Error).message}finally{busy=false}
 }
</script>
<details class="phase recon" bind:open={expanded}>
 <summary aria-label={'Balance Check '+a.name}>Balance Check</summary>
 {#if expanded}
 {#await report}<NataState kind="loading" title="Loading evidence…"/>{:then r}
 <p>Last reconciled · {r.lastReconciled?stamp(r.lastReconciled)+' WIB':'None'}</p>
 {#each r.observations as o}
  {const fmt=$derived((v:any)=>v==null?'Unknown':o.measure==='units'?v:money(v))}
  <details open={o===r.observations[0]}>
   <summary>{o.day} · {o.measure.replace('_',' ')} · {o.status}</summary>
   <div>
    <p>{stamp(o.observedAt)} WIB · {o.source.replace('_',' ')} · {o.verified?'Verified':'Unverified'}</p>
    {#each [['Book (IDR)',o.bookBalance==null?'Unknown':money(o.bookBalance)],['Comparable',fmt(o.comparable)],['Observed',fmt(o.observed)],['Variance',fmt(o.variance)],['At capture',fmt(o.varianceAtCapture)]] as [k,v]}
     <div class="pair"><span>{k}</span><b class={{warning:k==='Variance'&&o.variance!=='0'}}>{v}</b></div>
    {/each}
    {#if o.variance==null}<p>Belum ada pembanding yang setara pada waktu ini. Saldo tersedia bisa mencakup dana tertahan.</p>{/if}
    {#if o.valuationStatus}<p>Valuation · {o.valuationStatus}</p>{/if}
    <p>Ref · {o.ref} {o.pendingNote||''}</p>
    {#if o.candidateJournals.length}<p>Nominal cocok dengan jurnal #{o.candidateJournals.join(', #')}. Periksa bukti sebelum koreksi.</p>{/if}
   </div>
  </details>
 {:else}<NataState kind="hint" title="First observation" message="Gunakan saldo dari mutasi pada tanggal yang sama. Menyimpan bukti tidak mengubah saldo buku."/>{/each}
 <details><summary>Add observation</summary>
  <form onsubmit={e=>{e.preventDefault();save(false)}}>
   <label>As of<input type="date" required max={data.today} bind:value={day}/></label>
   <label>Time (WIB)<input type="time" required step="1" bind:value={time}/></label>
   <label>Measure<select bind:value={measure} onchange={()=>supersedes=''}>{#each measures as m}<option value={m}>{m.replace('_',' ')}</option>{/each}</select></label>
   <label>Observed {measure==='units'?'units':'(Rp)'}<input inputmode="decimal" placeholder="Unknown" bind:value={observed}/></label>
   <p class="wide">Saldo buku dibandingkan saat tutup hari (23:59:59 WIB). {a.kind==='credit'?'Tagihan periode berbeda dari seluruh utang kartu.':''} Observasi tidak membuat jurnal.</p>
   <label>Source<select bind:value={source}><option value="manual">Manual</option><option value="statement_import">Statement import</option></select></label>
   <label>Reference<input required={source==='statement_import'} placeholder="Auto for manual" bind:value={ref}/></label>
   <label>Pending items<input bind:value={pendingNote}/></label>
   <label>Supersedes<select bind:value={supersedes}><option value="">None</option>{#each r.observations.filter(o=>o.measure===measure&&!o.ref.startsWith('legacy:')) as o}<option value={o.ref}>{o.day} · {o.ref}</option>{/each}</select></label>
   <label><input type="checkbox" bind:checked={verified}/>Verified observation</label>
   <button class="primary" disabled={busy}>Save observation</button>
  </form>
 </details>
 {#if a.kind!=='investment'}
 <details><summary>Verified correction</summary>
  {#if amountsHidden}<p>Tampilkan nominal di bagian atas detail akun untuk meneruskan koreksi.</p>
  {:else}
  <p>Investasi, settlement, arisan, split, piutang dan belanja tujuan perlu alur khusus. Selisih saja bukan bukti.</p>
  <form onsubmit={e=>{e.preventDefault();save(true)}}>
   <label>Action<select bind:value={action} onchange={resetCorrection}><option value="record">Record missing entry</option><option value="revise">Revise</option><option value="reverse">Reverse ordinary entry</option>{#if ['bank','cash','wallet'].includes(a.kind)}<option value="managed">Reverse goal cash transfer</option>{/if}</select></label>
   {#if action!=='record'}
    <label>Original date<input type="date" required max={data.today} bind:value={searchDay} onchange={resetCorrection}/></label>
    {#await entries}<p>Loading…</p>{:then list}
     <label class="wide">Original journal<select required value={journal?.id??''} onchange={e=>pick(list.find(j=>String(j.id)===e.currentTarget.value))}>
      <option value="">Choose entry</option>{#each list.filter(j=>eligible(j,r.corrections)) as j}<option value={j.id}>#{j.id} · {j.kind} · {money(j.amount)} · {j.note??j.category_name??''}</option>{/each}
     </select></label>
     {#if managed}
      {#if !list.some(j=>eligible(j,r.corrections))}<p class="wide">Tidak ada transfer tujuan yang dapat diperiksa pada tanggal ini.</p>{/if}
      {#if journal}<p class="wide">#{journal.id} · {journal.details.from} → {journal.details.to} · {journal.details.goal} · {money(journal.amount)}</p>{/if}
      <p class="wide">Gunakan tanggal pembatalan aktual. Jurnal dan alokasi penyeimbang hanya dibuat jika bukti dan riwayat sesuai.</p>
     {/if}
    {:catch e}<p role="alert">{e.message}</p>{/await}
   {/if}
   <label>Posting date<input type="date" max={data.today} bind:value={date} required/></label>
   {#if action!=='reverse'&&!managed}
    <label>Kind<select disabled={action==='revise'} bind:value={kind}>{#each ['expense','refund','fee','tax','transfer'] as k}<option>{k}</option>{/each}</select></label>
    <label>Amount (Rp)<input required inputmode="decimal" bind:value={amount}/></label>
    {#if kind==='transfer'}<label>{action==='revise'&&journal?.details.to===a.id?'From':'To'}<select required bind:value={other}><option value="">Choose account</option>{#each data.accounts.filter(x=>x.id!==a.id&&['bank','wallet','cash'].includes(x.kind)) as x}<option value={x.id}>{x.name}</option>{/each}</select></label>
    {:else}<label>Category<select required bind:value={category}><option value="">Choose category</option>{#each data.categories.filter(x=>!x.archived) as x}<option value={x.id}>{x.name}</option>{/each}</select></label>{/if}
   {/if}
   <label>Reason<input required bind:value={reason}/></label><label>Evidence<input required bind:value={evidence}/></label>
   <label><input type="checkbox" required bind:checked={confirmed}/>I verified this journal</label>
   <button class="primary" disabled={busy||!confirmed||(action!=='record'&&!journal)}>{managed?'Reverse goal transfer':action==='reverse'?'Post reversal':action==='revise'?'Save revision':'Post correction'}</button>
   {#if managed}<button type="button" class="quiet" disabled={busy} onclick={()=>{resetCorrection();action='record'}}>Cancel reversal</button>{/if}
  </form>
  {/if}
 </details>{/if}
 {#if error}<p role="alert">{error}</p>{#if managed}<p>Periksa alokasi, mutasi berikutnya dan tautan Forecast. Jika ada pengembalian baru yang terbukti, catat melalui Savings Goals.</p>{/if}{/if}
 {#each r.corrections as c}<p>{stamp(c.recordedAt)} · {c.action} #{c.journal}  {c.originalJournal?'· Original #'+c.originalJournal:''} · {c.reason} · {c.evidence}</p>{/each}
 {:catch e}<NataState kind="error" message={e.message} label="Retry evidence" action={()=>rev++}/>{/await}
 {/if}
</details>
<style>.recon{width:100%;font-size:13px}.recon>summary{color:var(--brand);font-weight:650;cursor:pointer;padding:10px 0 10px 4px;min-height:42px}.recon[open]{padding-bottom:12px}</style>
