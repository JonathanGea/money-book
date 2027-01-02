<script lang="ts">
 import NataState from './NataState.svelte';
 import {onMount} from 'svelte';
 import Icon from './Icon.svelte';
 let {state:data, draft:initial, amountsHidden=false, showAmounts, close, submit}:{state:any,draft:any,amountsHidden?:boolean,showAmounts:()=>void,close:()=>void,submit:(payload:any)=>Promise<void>}=$props();
 let draft=$state<any>({...initial});
 let dialog:HTMLDialogElement;
 let busy=$state(false),error=$state('');
 const titles:Record<string,string>={
  instrument:'Holding settings',goal:'Savings goal',allocation:'Change allocation',goal_cash:'Move goal cash',
  buy:'Buy holding',sell:'Sell or redeem',valuation:'Market valuation',settle:'Confirm settlement',
  settlement_schedule:'Expected settlement',deposit:'Deposit terms',deposit_interest:'Credit interest',
  circle_terms:'Circle terms',circle_payout:'Record payout',circle_contribute:'Record contribution',circle_write_off:'Write off claim'
 };
 const action=$derived(draft.action);
 const maskedEdit=$derived(amountsHidden&&(initial.value!=null||initial.principal!=null));
 const ref=crypto.randomUUID();
 const cash=$derived(data.accounts.filter(a=>!a.archived&&['bank','cash','wallet'].includes(a.kind)));
 const assets=$derived([...cash,...data.accounts.filter(a=>!a.archived&&a.kind==='investment')]);
 const goals=$derived(data.wealth.goals.filter(g=>!g.archived));
 const holding=$derived(data.wealth.holdings.find(h=>h.account===draft.account));
 const units=$derived(holding?.quantityMode==='fraction'?'Fraction of original stake':'Units');
 const cashMovement=$derived(['buy','sell','goal_cash','circle_contribute','circle_payout'].includes(action)||action==='deposit_interest'&&draft.payout==='cash');
 const actual=$derived(['buy','sell','goal_cash','allocation','settle','deposit_interest','valuation'].includes(action)||action.startsWith('circle_'));
 onMount(()=>{
  const trigger=document.activeElement as HTMLElement;
  const y=window.scrollY;
  const previous=document.body.style.cssText;
  Object.assign(document.body.style,{position:'fixed',top:-y+'px',width:'100%',overflow:'hidden'});
  dialog.showModal();
  dialog.querySelector('h2')?.focus({preventScroll:true});
  return ()=>{
   dialog.close();
   document.body.style.cssText=previous;
   window.scrollTo(0,y);
   trigger?.focus({preventScroll:true});
  };
 });
 async function save(event:SubmitEvent){
  event.preventDefault();
  if(busy||maskedEdit)return;
  busy=true;
  error='';
  try{
   const payload:any={action,ref};
   for(const [key,value] of Object.entries(draft))if(value!==''&&value!=null)payload[key]=value;
   if(action==='sell'&&draft.exit_breakdown){
    payload.exit_breakdown=Object.fromEntries(Object.entries(draft.exit_breakdown).filter(([,v])=>v!==''));
   }
   if(action==='valuation'){
    if(draft.unit_price==='')payload.unit_price=null;
    if(draft.quoteMode!=='keep'){
     payload.net_quote=draft.quoteMode==='net'?draft.quote:null;
     payload.exit_cost=draft.quoteMode==='cost'?draft.quote:null;
    }
    if(draft.dateMode)payload.available_on=draft.available_on||null;
    delete payload.quoteMode;
    delete payload.quote;
    delete payload.dateMode;
   }
   if(action==='goal_cash'&&draft.kind!=='transfer')delete payload.account;
   if(action==='goal_cash'&&draft.kind==='transfer')delete payload.category;
   if(action==='deposit'&&draft.payout!=='capitalized')delete payload.capitalization_periods;
   if(action==='deposit_interest'&&!cashMovement){delete payload.cash;delete payload.goal}
   if(action==='instrument'&&draft.instrument==='deposit'&&draft.quantity_mode!=='fraction')throw Error('Choose fraction for deposits');
   await submit(payload);
   close();
  }catch(e){error=(e as Error).message}
  finally{busy=false}
 }
</script>
{#snippet field(key:string,label:string,type='decimal',required=false)}
 <label>{label}
 {#if type==='date'}<input type="date" {required} max={key==='date'?data.today:undefined} bind:value={draft[key]}/>
 {:else if type==='decimal'}<input inputmode="decimal" pattern="[0-9]+([.][0-9]+)?" placeholder={required?'Enter amount':'Unknown'} {required} bind:value={draft[key]}/>
 {:else}<input {required} bind:value={draft[key]}/>{/if}
 </label>
{/snippet}
{#snippet select(key:string,label:string,items:any[],empty='',disabled=false)}
 <label>{label}<select aria-label={label} required={!empty} {disabled} bind:value={draft[key]}>
 <option value="">{empty||'Choose…'}</option>
 {#each items as item}<option value={item.id??item}>{item.name??String(item).replaceAll('_',' ')}</option>{/each}
 </select></label>
{/snippet}
<dialog bind:this={dialog} class="wealth-sheet" aria-labelledby="wealth-title" oncancel={e=>{e.preventDefault();if(!busy)close()}}>
 <form onsubmit={save}>
  <header><h2 id="wealth-title" tabindex="-1">{titles[action]}</h2><button class="quiet" type="button" aria-label="Close editor" disabled={busy} onclick={close}><Icon name="close" size={18}/></button></header>
  {#if maskedEdit}
   <p>Tampilkan nominal untuk melihat dan mengubah nilai yang sudah tersimpan.</p>
   <button class="quiet" type="button" onclick={showAmounts}>Show amounts</button>
  {:else}
  {#if holding && action!=='allocation' && action!=='goal_cash'}<strong>{holding.name}</strong>{/if}
  {#if action==='instrument'}
   {@render select('instrument','Instrument',['share','fund','gold','crypto','deposit','bond','broker','custom'])}
   {@render select('quantity_mode','Quantity mode',['units','fraction'],'',!!holding.terms)}
   <p>Untuk saham tanpa unit atau deposito, pilih fraction. Pembelian awal dicatat sebagai 1 bagian penuh.</p>
   {@render select('liquidity','Liquidity',['sale','locked','uncertain','available'])}
   {@render field('available_on','Available from','date',draft.liquidity==='locked')}
   {@render field('settlement_days','Settlement days')}
  {:else if action==='goal'}
   {@render field('name','Goal name','text',true)}
   {@render field('target','Target (Rp)','decimal',true)}
   {@render field('due','Due date','date')}
   {@render select('plan','Linked event or annual plan',data.plans,'None')}
   <label class="check"><input type="checkbox" bind:checked={draft.emergency}/> Emergency fund</label>
   <label class="check"><input type="checkbox" bind:checked={draft.archived}/> Archived</label>
  {:else if action==='allocation'}
   {@render select('account','Account or holding',assets)}
   {@render select('direction','Purpose change',['reserve','release'])}
   {@render field('quantity',holding?units:'Cash (Rp)','decimal',true)}
   <p>Reserve mengalokasikan aset yang ada. Release mengembalikannya ke General Portfolio tanpa transaksi.</p>
  {:else if action==='goal_cash'}
   {@render select('kind','Movement',['transfer','expense','refund'])}
   {#if draft.kind==='transfer'}{@render select('account','Destination',cash)}
   {:else}{@render select('category','Category',data.categories.filter(c=>!c.archived))}{/if}
  {:else if action==='valuation'}
   {@render select('method','Valuation method',['market','nav','buyback','contract'],'Keep saved method')}
   {@render field('value','Current value (Rp)','decimal',true)}
   {#if holding.quantityMode==='units'}{@render field('units','Observed units')}{@render field('unit_price','Observed unit price (Rp)')}{/if}
   <label class="check"><input type="checkbox" bind:checked={draft.verified}/> Verified against statement</label>
   {@render select('quoteMode','Exit estimate',[{id:'keep',name:'Keep existing quote'},{id:'net',name:'Net quote after costs'},{id:'cost',name:'Total exit costs'},{id:'clear',name:'Unknown'}])}
   {#if ['net','cost'].includes(draft.quoteMode)}{@render field('quote',draft.quoteMode==='net'?'Net proceeds (Rp)':'Exit costs (Rp)','decimal',true)}{/if}
   <p>Jika spread sudah termasuk dalam harga buyback, masukkan hanya biaya tambahan. Isi 0 jika sudah dipastikan gratis.</p>
   <label class="check"><input type="checkbox" bind:checked={draft.dateMode}/> Update availability date</label>
   {#if draft.dateMode}{@render field('available_on','Available on','date')}{/if}
  {:else if action==='deposit'}
   {@render field('bank','Bank','text',true)}
   {@render field('principal','Principal (Rp)','decimal',true)}
   {@render field('opened','Open date','date',true)}
   {@render field('maturity','Maturity','date',true)}
   <p>Gunakan rasio desimal sesuai kontrak. Contoh 4% ditulis 0.04, enam bulan ditulis 0.5 tahun.</p>
   {@render field('annual_rate','Annual rate')}
   {@render field('interest_tax','Interest tax rate')}
   {@render field('term_year_fraction','Term in years')}
   {@render select('payout','Interest payout',['maturity','separate','capitalized'])}
   {#if draft.payout==='capitalized'}{@render field('capitalization_periods','Capitalization periods','decimal',true)}{/if}
   <label class="check"><input type="checkbox" bind:checked={draft.rollover}/> Automatic rollover</label>
   {@render select('early','Early redemption',['unknown','allowed','prohibited'])}
   {@render field('penalty_rate','Early penalty rate')}
   {@render select('forfeit_interest','Accrued interest',[{id:true,name:'Forfeited'},{id:false,name:'Retained'}],'Unknown')}
  {:else if action==='deposit_interest'}
   {@render select('payout','Credit to',['cash','capitalize'])}
  {:else if action==='circle_terms'}
   {@render field('incurred_total','Total committed contributions (Rp)')}
   {@render field('recovery_quote','Explicit recovery scenario (Rp)')}
   <p>Pastikan saldo awal slot cocok dengan jurnal rekening. Tanggal mulai pengelolaan akan dikunci.</p>
  {:else if action==='settle'}
   <p>Konfirmasi setelah dana diterima di rekening tujuan. Pencatatan ini hanya bisa dilakukan sekali.</p>
   {#if holding?.instrument==='deposit'}{@render field('interest_amount','Separate net interest (Rp)')}{/if}
  {/if}
  {#if ['deposit','circle_terms'].includes(action)}{@render field('effective','Effective date','date')}{/if}
  {#if action==='sell'}
   <details><summary>Exit breakdown</summary>
    <p>Rincian saja. Jangan kurangi lagi dari hasil bersih.</p>
    {#each ['commission','penalty','spread','withholding','other','forfeitedInterest'] as k}
     <label>{k==='forfeitedInterest'?'Forfeited interest':k}<input inputmode="decimal" placeholder="Unknown" oninput={e=>draft.exit_breakdown={...draft.exit_breakdown,[k]:e.currentTarget.value}}/></label>
    {/each}
   </details>
  {/if}
  {#if actual}{@render field('date',action==='circle_terms'?'Managed from':'Date','date',true)}{/if}
  {#if cashMovement}{@render select('cash','Cash account',cash)}{/if}
  {#if ['buy','sell'].includes(action)}
   {@render field('quantity',units,'decimal',true)}
   <p>Masukkan kas aktual setelah biaya dan pajak. Penjualan mengurangi alokasi secara proporsional hingga kas diterima.</p>
  {/if}
  {#if cashMovement||action==='circle_write_off'||action==='deposit_interest'}
   {@render field('amount',action==='sell'?'Net sale proceeds (Rp)':action==='buy'?'Total paid (Rp)':'Amount (Rp)','decimal',true)}
  {/if}
  {#if ['buy','deposit_interest'].includes(action)&&cashMovement}{@render select('goal','Assign to goal',goals,'General Portfolio')}{/if}
  {#if ['buy','sell','deposit_interest'].includes(action)||action==='settle'&&draft.interest_amount}
   {@render field('fees','Included fees (Rp)')}{@render field('taxes','Included taxes (Rp)')}
  {/if}
  {#if ['sell','settlement_schedule'].includes(action)}{@render field('expected_on','Expected settlement','date')}{/if}
  {#if action==='circle_write_off'}<label class="check"><input type="checkbox" required/> Confirm permanent write-off</label>{/if}
  <footer>{#if error}<NataState kind="error" message={error}/>{/if}<button class="primary" disabled={busy}>{busy?'Saving…':'Save'}</button></footer>
  {/if}
 </form>
</dialog>
<style>
 dialog.wealth-sheet{padding:0;border:0;inset:0 0 0 auto;margin:0;width:min(440px,100%);max-width:100%;height:100dvh;max-height:100dvh;background:var(--surface);color:var(--ink);overscroll-behavior:contain;border-radius:0}
 dialog::backdrop{background:#112a2566}
 form{display:grid;gap:15px;padding:0 22px;min-width:0}
 header,footer{position:sticky;z-index:1;background:var(--surface);padding:15px 0}
 header{top:0;display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid var(--line)}
 footer{bottom:0;border-top:1px solid var(--line);padding-bottom:max(16px,env(safe-area-inset-bottom))}
 footer button{width:100%}
 h2{font:650 23px var(--font-display);outline:0}
 label{display:grid;gap:6px;color:var(--ink);font-size:14px;font-weight:600;min-width:0}
 input:not([type=checkbox]),select{width:100%;min-width:0;min-height:46px;background:white;color:var(--ink);border:1px solid var(--control-line);border-radius:9px;padding:9px;font-size:16px}
 .check{display:flex;align-items:center;min-height:36px;gap:10px}
 .check input{width:20px;height:20px;accent-color:var(--brand)}
 p{font-size:13px;color:var(--muted);line-height:1.5}
 @media(max-width:700px){dialog.wealth-sheet{inset:auto 0 0;width:100%;height:auto;max-height:90dvh;border-radius:20px 20px 0 0}}
 @media(prefers-reduced-motion:no-preference){dialog[open]{animation:enter .18s ease-out} @keyframes enter{from{opacity:0;transform:translateY(12px)}}}
</style>
