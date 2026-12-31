<script lang="ts">
 import NataState from './NataState.svelte';
 let {api,money,month,today}:Record<string,any>=$props();
 let retry=$state(0);
 let basis=$state('conservative'), active=$state('');
 const end=$derived([today,new Date(Date.UTC(+month.slice(0,4),+month.slice(5),0)).toISOString().slice(0,10)].sort()[0]);
 const report=$derived(month>today.slice(0,7)?Promise.resolve(null):api('insights/wealth-change?start='+month+'-01&end='+end+'&basis='+basis+'&v='+retry));
 const labels={
 earnedIncome:['Earned income','Pendapatan di luar hasil investasi.'],
 externalCapital:['External capital','Modal masuk atau keluar yang ditandai secara eksplisit.'],
 consumption:['Consumption','Pengeluaran setelah pengembalian dana.'],
 netPortfolioIncome:['Portfolio income','Dividen dan bunga bersih yang sudah dibukukan.'],
 realizedPnL:['Realized P&L','Hasil jual bersih dikurangi biaya perolehan bagian terjual.'],
 unrealizedChange:['Unrealized change','Perubahan laba atau rugi aset tersisa setelah bagian terjual keluar.'],
 openingAdjustments:['Opening entries','Saldo awal yang dicatat di dalam periode ini.'],
 riskReclassification:['Risk change','Perubahan pengecualian hak tagih berisiko dari nilai konservatif.'],
 writeOffs:['Write-offs','Hak tagih yang sudah dikonfirmasi dihapus.'],
 residual:['Residual','Selisih yang belum dapat dijelaskan oleh jurnal dan valuasi.']
 };
 function bars(r:any){
  // Positions only. Labels and financial totals always come from the report.
  let x=+r.opening;
  const rows=Object.entries(labels).map(([id,[title,hint]])=>{
   const value=id==='residual'?r.residual:r.components[id],start=x;
   x+=Number(value);
   return {id,title,hint,value,start,end:x};
  });
  const points=rows.flatMap(b=>[b.start,b.end]),min=Math.min(...points),span=Math.max(...points)-min||1;
  return rows.map(b=>({...b,left:(Math.min(b.start,b.end)-min)/span*100,width:Math.abs(b.start-b.end)/span*100}));
 }
</script>
<section class="panel phase bridge">
 <div class="pair"><h2>Wealth change</h2><select aria-label="Wealth basis" bind:value={basis}><option value="conservative">Conservative</option><option value="nominal">Nominal</option></select></div>
 {#if month>today.slice(0,7)}<NataState kind="schedule" title="Future period" message="Pilih bulan berjalan atau bulan sebelumnya untuk melihat perubahan kekayaan."/>
 {:else}{#await report}<NataState kind="loading" title="Loading bridge…"/>
 {:then r}
 <div class="pair totals"><span>Opening · {r.openingDate}<strong>{money(r.opening)}</strong></span><span>Closing · {r.end}<strong>{money(r.closing)}</strong></span></div>
 <div class="pair"><b class={{warning:r.provisional}}>{r.provisional?'Provisional':'Net change'}</b><b class={{warning:+r.change<0}}>{+r.change>0?'+':''}{money(r.change)}</b></div>
 {#if r.missingValuationsOrTerms}<NataState kind="hint" title="Partial values" message="Valuasi atau ketentuan belum lengkap. Periksa data aset di Wealth."/>{/if}
 {#each bars(r) as b}
  {#if +b.value!==0||b.id==='residual'}
   <button class={['segment',{down:+b.value<0}]} aria-expanded={active===b.id} onclick={()=>active=active===b.id?'':b.id} onkeydown={e=>{if(e.key==='Escape')active=''}}>
    <span>{b.title}</span><b>{+b.value>0?'+':''}{money(b.value)}</b>
    <span class="track"><i style:left={b.left+'%'} style:width={b.width+'%'}></i></span>
    <small>{b.hint}</small>
   </button>
  {/if}
 {/each}
 <p>Posisi batang mengikuti nilai kumulatif. Transfer internal tidak mengubah kekayaan.</p>
 {:catch e}<NataState kind="error" message={e.message} label="Retry bridge" action={()=>retry++}/>{/await}{/if}
</section>
<style>
 .bridge{margin:16px 0}
 .totals{margin:15px 0;color:var(--muted);font-size:12px}
 .totals strong{display:block;font:680 clamp(16px,4.6vw,26px) var(--font-display);color:var(--brand)}
 .segment{display:grid;grid-template-columns:1fr auto;align-items:center;gap:5px 10px;width:100%;text-align:left;font-size:13px;padding:9px 0;min-height:46px}
 .segment b{color:var(--brand)}
 .down b{color:var(--warning)}
 .track{grid-column:1/-1;position:relative;background:var(--line);height:8px;border-radius:4px;overflow:hidden}
 i{position:absolute;background:var(--brand);height:100%;border-radius:3px}
 .down i{background:var(--warning)}
 small{display:none;grid-column:1/-1;color:var(--muted);font-size:13px}
 .segment[aria-expanded=true] small,.segment:focus-visible small{display:block}
 @media(hover:hover){.segment:hover small{display:block}}
 @media(min-width:800px){.segment{grid-template-columns:155px 1fr 160px}.track{grid-column:2;grid-row:1;height:13px}.segment b{text-align:right;grid-column:3}}
</style>
