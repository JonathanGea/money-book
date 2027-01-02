<script lang="ts">
 import NataState from './NataState.svelte';
 import Plan from './Plan.svelte';
 import Evidence from './Evidence.svelte';
 import {planReport} from './plan-report';
 import Icon from './Icon.svelte';
 import LineChart from './LineChart.svelte';
 import WealthEditor from './WealthEditor.svelte';
 import {accountIcon} from './icon-catalog';
 let {state:data,page,open,go,api,load,money,amountsHidden=false,showAmounts,notify}:Record<string,any>=$props();
 let draft=$state<any>(null);
 let version=$state(0);
 const report=$derived(page==='Savings Goals'&&planReport(api,data,version));
 const w=$derived(data.wealth);
 const portfolio=$derived(w.portfolio);
 const emergency=$derived(w.emergency);
 const fmt=(v:any)=>v==null?'Unknown':money(v);
 const signed=(v:any)=>v==null?'Unknown':(amountsHidden?'':Number(v)>0?'+':'')+money(v);
 const pct=(v:any)=>v==null?'Unknown':Number(v).toLocaleString('en',{maximumFractionDigits:1})+'%';
 const quantity=(v:any)=>v==null?'Unknown':String(v).replace(/(\.\d*?)0+$/,'$1').replace(/\.$/,'');
 const status=(v:string)=>v.replaceAll('_',' ');
 const edit=(action:string,data:any={})=>draft={action,...data};
 function configure(h:any){
  edit('instrument',{account:h.account,instrument:h.instrument,quantity_mode:h.quantityMode,liquidity:h.liquidity,
   available_on:h.terms?.availableOn,settlement_days:h.terms?.settlementDays});
 }
 function mark(h:any,v?:any){
  edit('valuation',{account:h.account,date:v?.day??data.today,value:v?.value,units:v?.units,unit_price:v?.unit_price,
   verified:v?.verified??false,method:v?'':'market',quoteMode:v?'keep':'clear',dateMode:false});
 }
 function terms(h:any,d:any){
  edit('deposit',{account:h.account,bank:d?.bank,principal:d?.principal,opened:d?.opened??data.today,maturity:d?.maturity,
   annual_rate:d?.annualRate,interest_tax:d?.interestTax,term_year_fraction:d?.termYearFraction,
   payout:d?.payout??'maturity',capitalization_periods:d?.capitalizationPeriods,rollover:d?.rollover??false,
   early:d?.early??'unknown',penalty_rate:d?.penaltyRate,forfeit_interest:d?.forfeitInterest??''});
 }
 function editGoal(g?:any){
  edit('goal',{goal:g?.id??crypto.randomUUID(),name:g?.name,target:g?.target,due:g?.due,plan:g?.plan??'',
   emergency:g?.emergency??false,archived:g?.archived??false});
 }
 async function submit(payload:any){
  await api(payload.action==='valuation'?'valuations':'wealth',payload);
  await load();
  notify('Saved');
 }
</script>
{#snippet rows(items:any[][])}
 <dl>{#each items as [label,value]}<div><dt>{label}</dt><dd>{value??'Unknown'}</dd></div>{/each}</dl>
{/snippet}
{#snippet slices(items:any[],byGoal:boolean)}
 {#each items as s}
  <div class="slice">
   <div><b>{byGoal?data.accounts.find(a=>a.id===s.account)?.name:w.goals.find(g=>g.id===s.goal)?.name??'General Portfolio'}</b>
    <small>{status(s.liquidity)} · {s.availableOn??'Date unknown'}{#if s.quantity!=null&&w.holdings.some(h=>h.account===s.account)} · {quantity(s.quantity)} {w.holdings.find(h=>h.account===s.account).quantityMode}{/if}</small>
   </div>
   <div><b>{fmt(s.gross??s.currentValue)}</b><small>Net {fmt(s.estimatedNet)}</small></div>
  </div>
 {:else}<p>Belum ada aset yang dialokasikan.</p>{/each}
{/snippet}
<div class="wealth-core">
 <nav aria-label="Wealth sections">
  {#each ['Wealth','Savings Goals','Savings Circle'] as route}
   <button aria-current={route===page?'page':undefined} onclick={()=>go(route)}>{route==='Wealth'?'Portfolio':route}</button>
  {/each}
 </nav>
 {#if page==='Wealth'}
 <section class="summary">
  <div><span>Portfolio market value</span><strong>{fmt(portfolio.currentValue)}</strong>
   <small>{w.asOf}{portfolio.provisional?' · Partial · '+portfolio.unvalued+' unvalued':''}</small></div>
  {@render rows([['Remaining cost',fmt(portfolio.remainingBasis)],['Unrealized P&L',signed(portfolio.unrealized)],['Realized P&L',signed(portfolio.realized)],['Net dividends',fmt(portfolio.netDividend)],['Net interest',fmt(portfolio.netInterest)]])}
 </section>
 <div class="book">
  <header><h2>Holdings</h2>{#if !data.snapshot}<button class="primary" onclick={()=>open('Account')}>Add holding</button>{/if}</header>
  {#each w.holdings as h (h.account)}
   {@const account=data.accounts.find(a=>a.id===h.account)}
   {@const d=w.deposits.find(item=>item.account===h.account)}
   {@const history=data.valuationHistory.filter(v=>v.account===h.account)}
   {@const points=history.filter(v=>v.verified).reverse().map((v,i)=>({x:i,y:Number(v.value),display:fmt(v.value),day:v.day}))}
   <details>
    <summary class="holding-summary"><span class="glyph"><Icon name={accountIcon(account)} size={22}/></span>
     <span><b>{h.name}</b><small class={{warn:!['current','contract','closed'].includes(h.valuationStatus)}}>{status(h.valuationStatus)} · {h.valuationOn??h.instrument}</small></span>
     <span><b>{fmt(h.currentValue)}</b><small class={{warn:Number(h.unrealized)<0}}>{signed(h.unrealized)}{h.unrealizedPct!=null?' · '+pct(h.unrealizedPct):''}</small></span>
    </summary>
    <div class="inside">
     <div class="actions">
      {#if !data.snapshot}<button class="primary" onclick={()=>mark(h)}>Add valuation</button>{/if}
      <button class="quiet" onclick={()=>configure(h)}>{h.terms?'Holding settings':'Set up holding'}</button>
      <button class="quiet" onclick={()=>open('Account',account)}>Edit account</button>
     </div>
     {#if h.terms}
      <div class="actions">
       <button class="quiet" onclick={()=>edit('buy',{account:h.account,date:data.today})}>Buy</button>
       <button class="quiet" onclick={()=>edit('sell',{account:h.account,date:data.today})}>Sell or redeem</button>
       {#if h.instrument==='deposit'}
        <button class="quiet" onclick={()=>terms(h,d)}>Deposit terms</button>
        {#if d}<button class="quiet" onclick={()=>edit('deposit_interest',{account:h.account,date:data.today,payout:'cash'})}>Credit interest</button>{/if}
       {/if}
      </div>
     {:else}<p>Atur instrumen dan satuan sebelum mencatat transaksi terkelola. Untuk saldo lama, masukkan unit terverifikasi saat menilai aset.</p>{/if}
     {@render rows([['Instrument',h.instrument],[h.quantityMode==='units'?'Units':'Stake fraction',quantity(h.quantity)],
      ['Observed unit price (Rp)',amountsHidden?fmt(h.unitPrice):quantity(h.unitPrice)],['Average cost',fmt(h.averageCost)],['Remaining basis',fmt(h.remainingBasis)],['Last observation',fmt(h.latestObservation)],
      ['Valuation method',h.valuationMethod],['Unrealized P&L',signed(h.unrealized)+' · '+pct(h.unrealizedPct)],['Disposed basis',fmt(h.disposedBasis)],['Realized P&L',signed(h.realized)+' · '+pct(h.realizedPct)],
      ['Net dividends',fmt(h.netDividend)],['Net interest',fmt(h.netInterest)],['Included fees & taxes',fmt(h.feesAndTaxes)+(h.tradeCostsIncomplete?' · Partial':'')],
      ['Estimated net proceeds',fmt(h.estimatedNet)],['Liquidity',status(h.liquidity)],['Available on',h.availableOn],
      ['Unsettled',fmt(h.unsettledProceeds)],['Settled',fmt(h.settledProceeds)]])}
      {#if !['current','closed','contract'].includes(h.valuationStatus)}
      <NataState kind="alert" title="Check valuation" message="Periksa tanggal dan jumlah kepemilikan. Tambahkan valuasi terverifikasi agar nilai pasar dapat diperbarui."/>
     {:else}<p>Kas masuk setelah settlement.</p>{/if}
     {#if d}
      <h3>{d.bank} · {status(d.status)}</h3>
      {@render rows([['Principal',fmt(d.principal)],['Maturity',d.maturity],['Projected interest',fmt(d.projectedInterest)],
       ['Projected payout',d.rollover?'Rollover':fmt(d.projectedPayout)],['Early redemption',d.early==='prohibited'?'Prohibited':fmt(d.earlyRedemption)],['Earliest estimate',d.earlyRedemptionOn]])}
      <p>Proyeksi jatuh tempo belum masuk kas. Catat pencairan dan bunga bersih sesuai mutasi bank.</p>
     {/if}
     <h3>Purpose</h3>
     {@render slices(w.allocations.filter(a=>a.account===h.account),false)}
     <button class="link" onclick={()=>go('Savings Goals')}>Manage allocations →</button>
     <Evidence {api} {money} {amountsHidden} subject={h.account}/>
     <h3>Valuation history</h3>
     {#if !amountsHidden&&points.length>1}
      {#key JSON.stringify(points)}
       <LineChart title="Verified valuations" lines={[{label:'Value',color:'var(--brand)',values:points}]} start={0} end={points.length-1} labels={[{x:0,label:points[0].day},{x:points.length-1,label:points.at(-1).day}]} pointLabel={i=>points[i].day}/>
      {/key}
     {/if}
     {#each history as v}
      <button class="history" onclick={()=>mark(h,v)}><span>{v.day} · {v.verified?'Verified':'Unverified'}</span><b>{fmt(v.value)}</b><small>Edit</small></button>
     {:else}<p>Belum ada valuasi.</p>{/each}
    </div>
   </details>
  {:else}<NataState kind="empty" title="No holdings yet" message="Gunakan Add holding untuk mulai mencatat aset dan nilai pasarnya."/>{/each}
 </div>
 <div class="book"><header><h2>Settlements</h2><b>{fmt(portfolio.unsettledProceeds)} pending</b></header>
  {#each w.settlements as s (s.trade)}
   <details><summary><span><b>{data.accounts.find(a=>a.id===s.account)?.name}</b><small>{s.tradeOn} · {status(s.status)}</small></span><span><b>{fmt(s.netProceeds)}</b><small>{s.settledOn??s.expectedOn??'Date unknown'}</small></span></summary>
    <div class="inside"><p>Tujuan kas · {data.accounts.find(a=>a.id===s.cash)?.name}</p>
     {@render rows([['Fees',fmt(s.fees)],['Taxes',fmt(s.taxes)],...Object.entries(s.exitBreakdown??{}).map(([k,v])=>[k==='forfeitedInterest'?'Forfeited interest':k,fmt(v)])])}
     <p>Biaya sudah termasuk.</p>
     {#if !s.settledOn}<div class="actions">
      <button class="primary" onclick={()=>edit('settle',{trade:s.trade,account:s.account,date:data.today})}>Confirm settlement</button>
      <button class="quiet" onclick={()=>edit('settlement_schedule',{trade:s.trade,expected_on:s.expectedOn})}>Change date</button>
     </div>{/if}
    </div>
   </details>
  {:else}<p>Belum ada hasil penjualan terkelola.</p>{/each}
 </div>
 {:else if page==='Savings Goals'}
  {@const f=w.protectedFunds}
  <section class="summary"><div><span>Protected Funds</span><strong>{fmt(f.currentValue)}</strong><small>{w.asOf}{f.provisional?' · Partial':''}</small></div>
   {@render rows([['Estimated net',fmt(f.estimatedNet)],['Ready now',fmt(f.readyNow)],['Sale or settlement',fmt(f.needsSaleOrSettlement)],['Locked',fmt(f.locked)],['Uncertain',fmt(f.uncertain)]])}
  </section>
  <div class="book"><header><h2>Goals</h2>{#if !data.snapshot}<button class="primary" onclick={()=>editGoal()}>Add goal</button>{/if}</header>
   {#each w.goals as g (g.id)}
    <details>
     <summary><span class="glyph"><Icon name={g.emergency?'shield':'star'} size={21}/></span>
      <span><b>{g.name}{g.archived?' · Archived':''}</b><small>{g.due??'No due date'}{g.provisional?' · Partial':''}</small></span>
      <span><b>{fmt(g.estimatedNet)}</b><small>{g.progressPct==null?'Net unknown':pct(g.progressPct)+' of nominal'}</small></span>
      {#if g.progressPct!=null}<progress value={Number(g.progressPct)} max="100" aria-label={g.name+' progress'}></progress>{/if}
     </summary>
     <div class="inside">
      <div class="actions"><button class="primary" onclick={()=>edit('allocation',{goal:g.id,direction:g.archived?'release':'reserve',date:data.today})}>Change allocation</button>
       <button class="quiet" onclick={()=>edit('goal_cash',{goal:g.id,kind:'transfer',date:data.today})}>Move goal cash</button>
       <button class="quiet" onclick={()=>editGoal(g)}>Edit goal</button></div>
      {@render rows([['Nominal target',fmt(g.target)],['Allocated cost',fmt(g.cost)],['Current value',fmt(g.currentValue)],['Estimated net',fmt(g.estimatedNet)],['Nominal shortfall',fmt(g.shortfall)],['Ready now',fmt(g.readyNow)],['Sale or settlement',fmt(g.needsSaleOrSettlement)],['Locked',fmt(g.locked)],['Uncertain',fmt(g.uncertain)],['Available on',g.availableOn]])}
      {#if g.due}{@render rows([['Net by due date',fmt(g.netByDue)],['Nominal due-date gap',fmt(g.shortfallByDue)]])}{/if}
      {#if g.plan}<p>{data.plans.find(p=>p.id===g.plan)?.name} · Spent {fmt(g.linkedSpending)}</p>{/if}
      <p class={{warn:g.provisional}}>{g.provisional?'Sebagian nilai, biaya atau tanggal belum diketahui. ':''}Progres memakai estimasi bersih.</p>
      {#if !g.archived}<Plan {api} {money} {report} {go} {editGoal} goal={g} today={data.today} refresh={()=>version++}/>{/if}
      <h3>Assigned assets</h3>{@render slices(w.allocations.filter(a=>a.goal===g.id),true)}
     </div>
    </details>
   {:else}<NataState kind="empty" title="No savings goals yet" message="Buat tujuan lalu pilih kas atau bagian investasi yang ingin disisihkan."/>{/each}
  </div>
  <div class="book"><header><h2>Emergency runway</h2><button class="link" onclick={()=>go('Settings')}>Settings →</button></header>
   {@render rows([['Ready now',fmt(emergency.readyNow)],['Monthly essentials',fmt(emergency.monthlyEssentialExpenses)],['Runway',emergency.runwayMonths==null?'Unknown':quantity(emergency.runwayMonths)+' months'],['Target months',emergency.targetMonths]])}
    {#if w.goals.length&&emergency.runwayMonths==null}<NataState kind="hint" title="Runway unavailable" message="Isi pengeluaran pokok sebulan normal yang terverifikasi di Financial settings. Hanya kas darurat siap pakai yang dihitung."/>
   {/if}
   <details><summary>General Portfolio</summary><div class="inside">{@render slices(w.allocations.filter(a=>!a.goal),true)}</div></details>
  </div>
  <Plan {api} {money} {report} {go} {editGoal} refresh={()=>version++} today={data.today}/>
 {:else}
  <section class="summary"><div><span>Conservative Net Worth</span><strong>{fmt(w.netWorth.conservative)}</strong><small>{w.asOf}{w.netWorth.provisional?' · Partial':''}</small></div>
   {@render rows([['Nominal net worth',fmt(w.netWorth.nominal)],['All claims at risk',fmt(w.netWorth.atRisk)],['Recovery scenario',fmt(w.netWorth.recoveryScenario)]])}
  </section>
  <div class="book"><header><h2>Circle slots</h2>{#if !data.snapshot}<button class="primary" onclick={()=>open('Savings Circle slot')}>Add slot</button>{/if}</header>
   {#if data.arisanSlots.length}<NataState kind="hint" title="Claims at risk" message="Hak arisan belum masuk kekayaan konservatif. Saat pencairan, hak berpindah ke kas. Iuran tersisa tetap menjadi kewajiban."/>{/if}
   {#each data.arisanSlots as slot (slot.id)}
    {@const c=w.circles.find(item=>item.id===slot.id)}
    <details><summary><span><b>{slot.name}</b><small>{slot.payout_day??'Date unknown'} · {c?Number(c.claim)>0?'Open claim':'Closed claim':'Opening record'}</small></span>
     <span><b>{fmt(c?c.claim:slot.payout_right)}</b><small>{c?'At risk':'Expected'}</small></span></summary>
     <div class="inside">
      <Evidence {api} {money} subject={slot.id} kind="circle"/>
      {@render rows([['Account',data.accounts.find(a=>a.id===slot.account)?.name],['Expected payout',fmt(slot.payout_right)],['Paid in',fmt(c?.paidIn??slot.opening_paid)],['Received',fmt(c?.received??slot.opening_received)],['Obligation',fmt(c?.obligation)],['Written off',fmt(c?.writtenOff)],['Recovery estimate',fmt(c?.recovery)]])}
      <div class="actions">
       <button class="quiet" onclick={()=>open('Savings Circle slot',slot)}>Edit slot</button>
       <button class="quiet" onclick={()=>edit('circle_terms',{slot:slot.id,date:slot.managed_from?.slice(0,10)??data.today,incurred_total:slot.incurred_total,recovery_quote:slot.recovery_quote})}>Circle terms</button>
       {#if c}
        {#each [['circle_contribute','Record contribution'],['circle_payout','Record payout'],['circle_write_off','Write off claim']] as [action,title]}
         <button class="quiet" onclick={()=>edit(action,{slot:slot.id,date:data.today})}>{title}</button>
        {/each}
       {/if}
      </div>
     </div>
    </details>
   {:else}<NataState kind="empty" title="No Circle slots" message={data.accounts.some(a=>a.kind==='arisan')?'Gunakan Add slot untuk mencatat hak dan iuran.':'Tambahkan rekening Savings Circle di Accounts, lalu buat slot.'}/>{/each}
   <button class="link" onclick={()=>go('Accounts')}>Manage accounts →</button>
  </div>
  <div class="book"><h2>Claims at risk</h2>
   {#each w.claims as claim}{@render rows([[claim.name,fmt(claim.nominal)]])}{:else}<p>Belum ada klaim terbuka.</p>{/each}
   <button class="link" onclick={()=>go('Receivables')}>Receivables →</button>
  </div>
 {/if}
</div>
{#if draft}<WealthEditor state={data} {draft} {amountsHidden} {showAmounts} close={()=>draft=null} {submit}/>{/if}
<style>
 .wealth-core{display:grid;gap:18px;min-width:0;grid-template-columns:minmax(0,1fr);font-variant-numeric:tabular-nums}
 nav,.actions,header,.slice,.history,summary,dl div{display:flex;align-items:center;gap:10px}
 nav{gap:4px;border-bottom:1px solid var(--line)}
 nav button,.link{font-size:13px;font-weight:650;min-height:44px;color:var(--brand-deep)}
 nav button{padding:0 10px;border-bottom:3px solid transparent;color:var(--muted)}
 nav button[aria-current]{border-color:var(--brand);color:var(--brand)}
 .summary{display:grid;gap:12px;padding:6px 0}
 .summary strong{display:block;font:700 clamp(26px,4vw,40px) var(--font-display);color:var(--brand);letter-spacing:-.04em;overflow-wrap:anywhere}
 .summary span,b{font-weight:650}
 .book{background:var(--surface);border:1px solid var(--line);border-radius:16px;padding:18px;min-width:0;align-self:start}
 h2,h3{font:650 21px var(--font-display);letter-spacing:-.03em}
 h3{font-size:17px;margin-top:18px}
 header,.slice,.history,dl div{justify-content:space-between}
 header{margin-bottom:10px;flex-wrap:wrap}
 details{border-top:1px solid var(--line)}
 summary{cursor:pointer;list-style:none;padding:var(--row-pad) 0;flex-wrap:wrap;min-height:var(--row-height);font:var(--row-title)}
 summary b{font:var(--row-title)}
 summary span:last-of-type b{font:var(--row-number);font-variant-numeric:tabular-nums}
 summary small{font-size:var(--row-caption);font-weight:400}
 summary::-webkit-details-marker{display:none}
 summary:after{content:'View details';font-size:12px;color:var(--brand);font-weight:650}
 details[open]>summary:after{content:'Hide details'}
 summary span:not(.glyph){flex:1;min-width:0;overflow-wrap:anywhere}
 summary span:last-of-type,.slice div:last-child,dd{text-align:right}
 .glyph{display:grid;place-items:center;width:36px;height:36px;border-radius:12px;background:var(--brand-soft);color:var(--brand)}
 small,p,dt{color:var(--muted);line-height:1.5}
 small{display:block;font-size:12px;margin-top:3px}
 .warn{color:var(--warning)}
 p{font-size:13px;margin:10px 0}
 .actions{flex-wrap:wrap;margin-bottom:10px;gap:7px}
 .actions button,header button{font-size:13px;padding:8px 12px;min-height:44px}
 dl{margin:0}
 dl div,.history,.slice{padding:9px 0;font-size:14px;overflow-wrap:anywhere}
 dd{margin:0;font-weight:650}
 .history{width:100%;min-height:46px;color:var(--brand-deep)}
 .inside{padding-bottom:16px;min-width:0}
 .inside :global(.chart-bleed){margin:0;width:100%}
 progress{order:5;width:100%;height:6px}
 @media(min-width:960px){.wealth-core{grid-template-columns:minmax(0,1.5fr) minmax(0,1fr);gap:22px}nav,.summary{grid-column:1/-1}.summary{grid-template-columns:1fr 1fr;align-items:center}.summary dl{display:grid;grid-template-columns:1fr 1fr;gap:8px 20px}.summary dl div{display:grid;gap:2px}.summary dd{text-align:left}}
 @media(max-width:600px){.book{padding:14px}.summary dl div{padding:4px 0}nav button{padding:0 5px;font-size:12px;flex:auto}.wealth-core{gap:12px}.slice{font-size:13px}.glyph{flex:none}}
 @media(max-width:600px){
  .holding-summary{row-gap:4px}
  .holding-summary:after{flex-basis:100%;text-align:right}
  .holding-summary span:last-of-type{flex:0 0 43%}
  .holding-summary span:last-of-type b{white-space:nowrap}
 }
</style>
