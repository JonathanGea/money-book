<script lang="ts">
 import PocketArt from './PocketArt.svelte';
 import Icon from './Icon.svelte';
 import {topics} from './guide-topics';
 let {ongo}:{ongo:(route:string)=>void}=$props();
 let query=$state('');
 let page=$state('');
 const pages=[...new Set(topics.map(t=>t.page))];
 const aliases:Record<string,string>={Overview:'Home',Transactions:'Activity',Dashboard:'Insights',Accounts:'rekening kartu kredit',Wealth:'investasi saham deposito',Forecast:'proyeksi bonus', 'Savings Circle':'arisan',Receivables:'piutang','Savings Goals':'tabungan dana darurat'};
 const normalize=(s:string)=>s.toLowerCase().replace(/[’']/g,'');
 let search:HTMLInputElement;
 const terms=$derived(normalize(query.trim()).split(/\s+/));
 const results=$derived(topics.filter(t=>{
  if(page && t.page!==page)return false;
  const text=normalize([t.page,aliases[t.page],t.title,t.why,t.detail,t.example,...t.flows.flat()].join(' '));
  return terms.every(word=>text.includes(word));
 }));
 function clear(){query='';page='';search.focus()}
</script>
<div class="guide-layout">
 <div class="tools">
  <section class="plan-summary"><div><h2>How it works</h2><p>Cari halaman atau angka untuk melihat asalnya dan contoh perhitungannya.</p></div><PocketArt pose="ledger"/></section>
  <label class="category-search">
   <Icon name="search" size={18}/>
   <input type="search" aria-label="Search Guide" placeholder="Search pages or metrics" bind:this={search} bind:value={query}/>
  </label>
  <select aria-label="Filter by page" bind:value={page}>
   <option value="">All pages</option>
   {#each pages as name}<option value={name}>{name}</option>{/each}
  </select>
  <div class="count"><span role="status">{results.length} {results.length===1?'topic':'topics'}</span>
   {#if query||page}<button class="link" onclick={clear}>{page?'Reset filters':'Clear search'}</button>{/if}
  </div>
 </div>
 <section class="panel topics" aria-label="Guide topics">
  {#each results as t (t.title)}
   <details data-page-name={t.page}>
    <summary>
     <span class="identity-icon"><Icon name={t.icon} size={21}/></span>
     <span><small>{t.page}</small><strong>{t.title}</strong></span>
     <span class="action"><span class="closed">View</span><span class="opened">Hide</span></span>
    </summary>
    <div class="explanation" lang="id">
     <p>{t.why}</p>
     {#each t.flows as flow}
      <ol role="list" aria-label="Alur dana">
       {#each flow as node,i}
        <li>{#if i}<span aria-hidden="true">→</span>{/if}<b>{node}</b></li>
       {/each}
      </ol>
     {/each}
     <h3 lang="en">Example</h3>
     <p>{t.example}</p>
     <details class="rules">
      <summary lang="en"><span class="closed">View calculation &amp; rules</span><span class="opened">Hide calculation &amp; rules</span></summary>
      <p>{t.detail}</p>
     </details>
     {#if !['Guide','Login'].includes(t.page)}
      <button lang="en" class="quiet" onclick={()=>ongo(t.page)}>Open {t.page}</button>
     {/if}
    </div>
   </details>
  {:else}
   <h2>No matching topics</h2><p>Coba nama halaman atau istilah yang lebih singkat.</p>
  {/each}
 </section>
</div>
<style>
 .tools,.topics{min-width:0;align-self:start}
 .category-search{margin:16px 2px 0}
 select{margin:10px 2px 0;width:calc(100% - 4px);padding:0 12px;min-height:46px;border-radius:12px;background:var(--surface);border:1px solid var(--line);font-size:16px;color:var(--ink)}
 .count button{min-height:44px}
 .topics summary{scroll-margin-block:78px}
 .count{display:flex;justify-content:space-between;align-items:center;min-height:44px;font-size:13px;color:var(--muted)}
 .topics>details+details{border-top:1px solid var(--line)}
 summary{min-height:44px;cursor:pointer;color:var(--brand);font-weight:650;font-size:14px}
 .topics>details>summary{display:grid;grid-template-columns:36px 1fr auto;align-items:center;gap:12px;padding:12px 0;min-height:68px;color:var(--ink)}
 small,strong{display:block;overflow-wrap:anywhere}
 small{font-size:12px;color:var(--muted);font-weight:500;margin-bottom:2px}
 strong{font-size:16px;font-weight:650;line-height:1.28}
 .action,details[open]>summary strong{color:var(--brand)}
 details:not([open])>summary .opened,details[open]>summary .closed{display:none}
 summary:focus-visible{outline-offset:-2px;border-radius:8px}
 .explanation{padding:0 0 16px 48px;max-width:69ch}
 h3{font-size:14px;color:var(--brand-deep);margin:16px 0 4px;font-weight:700}
 p{font-size:15px;line-height:1.6;overflow-wrap:anywhere}
 .rules summary{display:flex;align-items:center;margin:4px 0}
 .rules p{font-size:14px;margin:0 0 16px}
 ol{display:flex;align-items:stretch;gap:5px;margin:12px 0;list-style:none;padding:0}
 li{display:flex;align-items:center;gap:5px;flex:1 1 0;min-width:0;color:var(--brand)}
 li b{display:grid;place-items:center;width:100%;height:100%;padding:10px 6px;border-radius:10px;background:var(--brand-soft);color:var(--brand-deep);font-size:13px;text-align:center;font-weight:600;overflow-wrap:anywhere}
 li:last-child b{background:var(--brand);color:var(--white)}
 @media(min-width:1000px){.tools{position:sticky;top:24px}}
 @media(max-width:650px){.explanation{padding-left:0}.category-search{margin-top:12px}.guide-layout{gap:0}}
 @media(max-width:480px){ol,li{flex-direction:column;gap:2px}li{flex:auto}li span{transform:rotate(90deg);line-height:16px}li b{padding:8px;font-size:14px}}
 @media(prefers-reduced-motion:no-preference){details[open]>.explanation{animation:fade-in .18s ease-out}@keyframes fade-in{from{opacity:.3}}}
</style>
