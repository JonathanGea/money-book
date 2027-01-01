<script lang="ts">
 import NataState from './NataState.svelte';
 import Evidence from './Evidence.svelte';
 let {api,money,report,goal=null,refresh,go,editGoal,today}:Record<string,any>=$props();
 let choices=$state<Record<string,{date:string,amount:string}>>({});
 let draft=$state<any>(null),busy=$state(false),error=$state(''),scenario=$state.raw<any>(null),overrides=$state<any>({});
 const fmt=(v:any)=>v==null?'Unknown':money(v);
 function edit(g:any){
  draft={ref:crypto.randomUUID(),goal:g.goal,priority:String(g.priority),mode:g.mode,baseDate:g.assumptions?.baseDate??today,
   basePrice:g.assumptions?.basePrice??g.nominalTarget,growthRate:g.assumptions?.growthRate??'',contribution:g.contribution??''};
  error='';
 }
 async function save(){
  busy=true;error='';
  try{
   const payload={...draft};
   if(!payload.contribution)delete payload.contribution;
   if(payload.mode==='nominal'){delete payload.baseDate;delete payload.basePrice;delete payload.growthRate}
   else if(payload.growthRate==='')payload.growthRate=null;
   await api('goals/plan-settings',payload);draft=null;refresh();
  }catch(e){error=(e as Error).message}finally{busy=false}
 }
 async function compare(r:any){
  busy=true;error='';
  try{
   const goals=r.goals.map(g=>({goal:g.goal,...Object.fromEntries(Object.entries(overrides[g.goal]??{}).filter(([,v])=>v!==''))}));
   const through=[r.through,...Object.values(choices).map(x=>x.date),...goals.map(g=>g.due).filter(Boolean)].sort().at(-1);
   const optionalIncome=r.optionalIncome.filter(x=>choices[x.ref]&&x.status==='uncertain').map(x=>({ref:x.ref,...choices[x.ref]}));
   const result=await api('goals/plan/compare',{through,goals,optionalIncome});
   scenario={base:r,result:result.scenario,original:result.base};
  }catch(e){error=(e as Error).message}finally{busy=false}
 }
</script>
{#snippet line(k:string,v:any)}
 <div class="pair"><span>{k}</span><b>{v??'Unknown'}</b></div>
{/snippet}
<div class={['phase planner',{panel:!goal}]}>
 {#await report}{#if !goal}<NataState kind="loading" title="Loading savings plan…"/>{/if}
 {:then baseline}
 {const r=$derived(scenario?.base===baseline?scenario.result:baseline)}
 {#if goal}
  {const g=$derived(r.goals.find(g=>g.goal===goal.id))}
  {#if g}
   <h3>Funding plan · {g.status.replaceAll('_',' ')}</h3>
   <p>{g.mode==='today_price'?"Today's Price":"Future Target"} · {g.due??'No deadline'} · Priority {g.priority}</p>
   {#if g.mode==='today_price'}<p>{fmt(g.assumptions.basePrice)} · {g.assumptions.baseDate} · Annual growth {g.assumptions.growthRate==null?'unknown':Number(g.assumptions.growthRate).toLocaleString('en',{style:'percent',maximumFractionDigits:10})}</p>{/if}
   {@render line('Estimated target',fmt(g.target))}
   {@render line('Ready now',fmt(g.ready))}
   {@render line('Estimated by deadline',g.due?fmt(g.estimatedByDue):'Unknown')}
   {@render line('Target gap',fmt(g.gap))}
   {#if g.status==='funded'&&!g.unknownAssets&&!goal.provisional}
    <NataState kind="milestone" title="Target covered" message="Estimasi bersih pada tenggat sudah mencukupi. Periksa kas siap pakai sebelum membayar."/>
   {:else if g.status==='missing_date'}<NataState kind="schedule" title="Set a deadline" message="Tambahkan tenggat untuk melihat berapa kali gaji tersisa."/>
   {:else if g.status==='unknown_target'}<NataState kind="hint" title="Check assumptions" message="Periksa harga dasar, pertumbuhan tahunan dan tenggat."/>{/if}
   {#if g.unknownAssets}<p class="warning">Partial · {g.unknownAssets} aset belum punya nilai atau tanggal pasti.</p>{/if}
   {#if +g.linkedForecastCommitment}{@render line('Already in forecast',fmt(g.linkedForecastCommitment))}{@render line('Additional gap',fmt(g.planningGap))}{/if}
   {@render line('Eligible pay cycles',g.eligibleCycles)}
   {@render line('Required per cycle',g.status==='outside_horizon'?'Outside horizon':fmt(g.recommended))}
   {#if g.contribution!=null}{@render line('Planned per cycle',fmt(g.contribution))}{/if}
   <div class="pair"><button class="quiet" onclick={()=>edit(g)}>Edit assumptions</button><button class="link" onclick={()=>editGoal(goal)}>Edit deadline</button></div>
   {#if draft}
    <form onsubmit={e=>{e.preventDefault();save()}}>
     <label class="wide">Target mode<select bind:value={draft.mode}><option value="nominal">Future Target</option><option value="today_price">Today's Price</option></select></label>
     {#if draft.mode==='today_price'}
      <label>Base price (Rp)<input required inputmode="decimal" bind:value={draft.basePrice}/></label>
      <label>Base date<input type="date" required max={today} bind:value={draft.baseDate}/></label>
      <label class="wide">Annual growth ratio<input inputmode="decimal" placeholder="0.04 = 4%" bind:value={draft.growthRate}/></label>
      <p class="wide">Kosong berarti belum diketahui. Isi 0 jika harga diperkirakan tetap. Asumsi ini tidak mengubah saldo.</p>
     {:else}<p class="wide">Target nominal dipakai langsung tanpa kenaikan harga tambahan.</p>{/if}
     <label>Priority (1 first)<input required inputmode="numeric" pattern={"[1-9][0-9]{0,3}"} bind:value={draft.priority}/></label>
     <label>Per cycle (Rp)<input inputmode="decimal" placeholder="Recommended" bind:value={draft.contribution}/></label>
     <button class="quiet" type="button" onclick={()=>draft=null}>Cancel</button><button class="primary" disabled={busy}>Save assumptions</button>
    </form>
   {/if}
   <Evidence {api} {money} subject={g.goal} kind="goal"/>
  {/if}
 {:else}
  <div class="pair"><h2>Savings plan</h2><button class="link" onclick={()=>go(editGoal?'Forecast':'Savings Goals')}>{editGoal?'Forecast':'Savings Goals'} →</button></div>
  <p>{r.asOf} → {r.through} {r.provisional?'· Provisional':''} · Cash floor {fmt(r.cashFloor)}</p>
  {#if r!==baseline}<div class="pair"><b class="accent">What-if · Unsaved</b><button class="quiet" onclick={()=>{scenario=null;overrides={};choices={}}}>Reset scenario</button></div>{/if}
  <p>Current operating cash · {fmt(baseline.openingOperatingCash)}</p>
  <h3>{r===baseline?'Base estimate':'Scenario estimate'}</h3>
  {#if r!==baseline}
   <div role="status">
    {#each r.selectedOptionalIncome as x}
     <p>{x.title} · {x.date} · {x.status} · {fmt(x.amount)} · Included {fmt(x.includedAmount)}</p>
    {/each}
    <p>Batas kas selama siklus tetap berlaku. Alokasi aktual tidak berubah.</p>
   </div>
  {/if}
  {#if r.firstFundingGap}<p class="warning">First funding gap · {r.firstFundingGap}</p>{/if}
  <div class="columns">
   <div>
    {#each r.cycles as c,i}
     <details open={i===0}>
      <summary>{c.payday} · {+c.gap?'Gap '+fmt(c.gap):'Surplus '+fmt(c.surplus)}</summary>
      <div>
       <p>Through {c.through}</p>
       {#if r!==baseline}
        {@render line('Base surplus',fmt(scenario.original.cycles[i]?.surplus))}
        {@render line('Base gap',fmt(scenario.original.cycles[i]?.gap))}
        {@render line('Optional income',fmt(c.optionalIncome))}
       {/if}
       {@render line('Confirmed income',fmt(r===baseline?c.income:scenario.original.cycles[i]?.income))}
       {@render line('Obligations',fmt(c.obligations))}
       {@render line('Surplus',fmt(c.surplus))}
       {@render line('Requested',fmt(c.requested))}
       {@render line('Planned funding',fmt(c.allocated))}
       {@render line(r===baseline?'Funding gap':'Scenario gap',fmt(c.gap))}
       {#each c.goals as x}{@render line(r.goals.find(g=>g.goal===x.goal)?.name,fmt(x.funded)+' / '+fmt(x.requested))}{/each}
      </div>
     </details>
    {:else}<p class="warning">Belum ada tanggal gaji dalam periode ini. Tambahkan jadwal dengan referensi salary di Forecast.</p>{/each}
   </div>
   <div>
    <h3>After planned contributions</h3>
    {#each r.goals as g}
     <div class="pair"><b>{g.name}</b><b>{fmt(r.goalRemaining[g.goal])} left</b></div>
     <p>Priority {g.priority} · {g.due??'No deadline'} · {g.status.replaceAll('_',' ')} · {g.eligibleCycles} {g.eligibleCycles===1?'cycle':'cycles'} · {g.status==='outside_horizon'?'—':fmt(g.recommended)} / cycle</p>
    {:else}<p>Tambahkan tujuan di Savings Goals.</p>{/each}
    {#if r.goals.length}
     <details><summary>Optional income · {baseline.optionalIncome.length}</summary>
      {#each baseline.optionalIncome as x}
       <label><input type="checkbox" checked={!!choices[x.ref]&&x.status==='uncertain'} disabled={x.status!=='uncertain'||busy} onchange={e=>{
        scenario=null;
        if(e.currentTarget.checked)choices[x.ref]={date:x.day,amount:x.amount};
        else delete choices[x.ref];
       }}/>{x.title} · {x.day} · {fmt(x.amount)}</label>
       {#if x.status!=='uncertain'}<p>{x.status==='posted'?'Actual linked · Excluded':'Needs review · Excluded'}</p>
       {:else if choices[x.ref]}
        <label>Expected date<input type="date" required form="income-test" disabled={busy} bind:value={choices[x.ref].date} oninput={()=>scenario=null}/></label>
        <label>Expected amount (Rp)<input inputmode="decimal" required form="income-test" disabled={busy} bind:value={choices[x.ref].amount} oninput={()=>scenario=null}/></label>
       {/if}
      {:else}<p>Tambahkan bonus, THR atau pencairan opsional di Forecast.</p>{/each}
      <p>Sesuaikan tanggal dan nominal. Tautkan penerimaan aktual di Forecast agar tidak dihitung lagi.</p>
      <form id="income-test" onsubmit={e=>{e.preventDefault();compare(baseline)}}>
       <button class="primary wide" disabled={busy}>Compare funding</button>
      </form>
      {#if r!==baseline}<div role="status">
       <h3>Estimated remaining gap</h3>
       {#each r.goals as g}
        {@render line(g.name+' · Base',fmt(scenario.original.goalRemaining[g.goal]))}
        {@render line('With scenario',fmt(r.goalRemaining[g.goal]))}
       {/each}
      </div>{/if}
     </details>
     <details><summary>Compare scenarios</summary>
      <form onsubmit={e=>{e.preventDefault();compare(baseline)}}>
       {#each baseline.goals as g}
        <h3 class="wide">{g.name}</h3>
        {#each [['due','Deadline'],['target','Future target (Rp)'],['priority','Priority'],['contribution','Per cycle (Rp)']] as [key,label]}
         <label>{label}<input disabled={busy} type={key==='due'?'date':'text'} value={overrides[g.goal]?.[key]??''} placeholder={String(g[key]??'Default')} oninput={e=>{scenario=null;overrides[g.goal]={...overrides[g.goal],[key]:e.currentTarget.value}}}/></label>
        {/each}
       {/each}
       <p class="wide">Target sudah nominal. Perhitungan mengikuti pilihan Optional income.</p>
       <button class="primary wide" disabled={busy}>Run what-if</button>
      </form>
     </details>
    {/if}
   </div>
  </div>
 {/if}
 {:catch e}{#if goal}<p class="warning">Rencana belum tersedia.</p>{:else}<NataState kind="error" message={e.message} label="Retry plan" action={refresh}/>{/if}{/await}
 {#if error}<p role="alert">{error}</p>{/if}
</div>
<style>.planner{margin-top:14px}.columns>div{min-width:0}.columns>div:first-child{max-height:460px;overflow:auto;padding-right:6px} @media(max-width:759px){.columns>div:first-child{max-height:390px}}</style>
