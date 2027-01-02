<script lang="ts">
 import NataState from './NataState.svelte';
 let {api,subject,money,amountsHidden=false,kind='holding'}:Record<string,any>=$props();
 let retry=$state(0);
 let expanded=$state(false);
 const history:any=$derived(expanded&&api('wealth/history/'+encodeURIComponent(subject)+'?v='+retry));
 const fields=['bank','principal','opened','maturity','annual_rate','interest_tax','term_year_fraction','rollover','payout','capitalization_periods','early','penalty_rate','forfeit_interest','payout_right','payout_due','incurred_total','recovery_quote','opening_paid','opening_received','mode','basePrice','baseDate','growthRate','priority','contribution','method','verified','value','units','unit_price','net_quote','exit_cost','available_on'];
 const rupiah=['principal','payout_right','incurred_total','recovery_quote','opening_paid','opening_received','basePrice','contribution','value','net_quote','exit_cost'];
 const show=(k:string,v:any)=>v==null?'Unknown':typeof v==='boolean'?(v?'Yes':'No'):(rupiah.includes(k)||k==='unit_price'&&amountsHidden)?money(v):String(v).replaceAll('_',' ');
</script>
<div class="phase"><details bind:open={expanded}><summary>{kind==='goal'?'Plan history':kind==='circle'?'Terms history':'Valuation & contract history'}</summary>
 {#if expanded}{#await history}<NataState kind="loading" title="Loading versions…"/>{:then h}
  {#each kind==='goal'?h.goalPlan:kind==='circle'?h.terms.filter(t=>t.kind.includes('circle')):[...h.terms.filter(t=>t.kind==='deposit'),...h.observations] as row}
   {const obj=$derived(row.settings??row.terms??row.observation)}
   <details><summary>{row.date??row.effective} · {row.kind??(row.settings?'Plan':'Valuation')} {row.version?'#'+row.version:''}</summary>
    {#each fields.filter(k=>k in obj) as k}<div class="pair"><span class="key">{k.replaceAll('_',' ').replace(/([A-Z])/g,' $1')}</span><b>{show(k,obj[k])}</b></div>{/each}
    <p>Recorded · {new Date(row.recordedAt).toLocaleString('en-GB',{timeZone:'Asia/Jakarta'})} WIB</p>
   </details>
  {:else}<p>Belum ada versi tersimpan.</p>{/each}
 {:catch e}<NataState kind="error" message={e.message} label="Retry history" action={()=>retry++}/>{/await}{/if}
</details></div>

<style>.key::first-letter{text-transform:uppercase}</style>
