<script lang="ts">
 import {onDestroy,untrack} from 'svelte';
 import Choice from './Choice.svelte';
 import Icon from './Icon.svelte';
 import PeriodPicker from './PeriodPicker.svelte';

 type Option={value:string|number,label:string,icon?:string};
 type Filters={search:string,from:string,to:string,account:string,category:string,plan:string};
 type Key=Exclude<keyof Filters,'search'>;
 let {resultLabel,applied,accounts,categories,plans,today,apply}:{
  resultLabel:string,applied:Filters,accounts:Option[],categories:Option[],plans:Option[],today:string,apply:(values:Filters)=>void
 }=$props();
 const keys:Key[]=['from','to','account','category','plan'];
 let expanded=$state(false);
 let draft=$state<Filters>(untrack(()=>({...applied})));
 let search=$state(untrack(()=>applied.search));
 let trigger:HTMLButtonElement,input:HTMLInputElement;
 let pending:number;
 let active=$derived(keys.filter(k=>applied[k]));
 let invalid=$derived(!!draft.from&&!!draft.to&&draft.from>draft.to);
 const date=new Intl.DateTimeFormat('en-GB',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'});
 function describe(k:Key){
  const value=applied[k];
  if(k==='from'||k==='to')return (k==='from'?'From ':'Until ')+date.format(new Date(value+'T00:00Z'));
  return ({account:accounts,category:categories,plan:plans})[k].find(o=>String(o.value)===String(value))?.label??value;
 }
 function runSearch(){
  clearTimeout(pending);
  if(search.trim()!==applied.search)apply({...applied,search:search.trim()});
 }
 function schedule(value:string){
  search=value;
  clearTimeout(pending);
  pending=window.setTimeout(runSearch,200);
 }
 onDestroy(()=>clearTimeout(pending));
 function toggle(){
  draft={...applied};
  expanded=!expanded;
  trigger.focus({preventScroll:true});
 }
 function commit(values:Filters){
  clearTimeout(pending);
  expanded=false;
  trigger.focus({preventScroll:true});
  apply({...values,search:search.trim()});
 }
 export function reset(){
  search='';
  commit({search:'',from:'',to:'',account:'',category:'',plan:''});
 }
 function escape(event:KeyboardEvent){
  if(event.key==='Escape'&&expanded&&!event.defaultPrevented&&!document.querySelector(':popover-open')){
   event.preventDefault();toggle();
  }
 }
</script>

<svelte:window onkeydown={escape}/>
<div class="activity-query">
 <div class="tools">
  <span class="entry-count" role="status">{resultLabel}</span>
  <form role="search" onsubmit={e=>{e.preventDefault();runSearch();input.blur()}}>
   <Icon name="search"/>
   <input type="search" aria-label="Search" enterkeyhint="search" placeholder="Search transactions" value={search} bind:this={input} oninput={e=>schedule(e.currentTarget.value)}/>
   {#if search}<button type="button" aria-label="Clear search" onclick={()=>{search='';runSearch();input.focus()}}><Icon name="close" size={17}/></button>{/if}
  </form>
  <button class="refine" bind:this={trigger} aria-expanded={expanded} aria-controls="activity-options" onclick={toggle}>
   <Icon name="sliders" size={19}/>Filters{#if active.length}<span>{active.length}</span>{/if}
  </button>
 </div>
 <div class={["disclosure",{expanded}]} id="activity-options" inert={!expanded}>
  <div>
   <form class="criteria" onsubmit={e=>{e.preventDefault();if(!invalid)commit(draft)}}>
    <div class="dates">
     <PeriodPicker label="From" {today} bind:value={draft.from}/>
     <PeriodPicker label="Until" {today} bind:value={draft.to}/>
    </div>
    {#if invalid}<p role="alert">Choose an end date on or after the start date.</p>{/if}
    <Choice label="Account" bind:value={draft.account} options={[{value:'',label:'All accounts'},...accounts]}/>
    <Choice label="Category" bind:value={draft.category} options={[{value:'',label:'All categories'},...categories]}/>
    <Choice label="Plan" bind:value={draft.plan} options={[{value:'',label:'All plans'},...plans]}/>
    <div class="actions">
     <button class="link" type="button" onclick={reset}>Reset all</button>
     <button class="primary" disabled={invalid}>Apply filters</button>
    </div>
   </form>
  </div>
 </div>
 {#if !expanded&&active.length}
  <div class="applied" role="group" aria-label="Active filters">
   {#each active as k}
    <button aria-label={'Remove '+k+' filter: '+describe(k)} onclick={()=>commit({...applied,[k]:''})}><span>{describe(k)}<Icon name="close" size={15}/></span></button>
   {/each}
   {#if active.length>1}<button class="link" onclick={reset}>Reset all</button>{/if}
  </div>
 {/if}
</div>

<style>
 .activity-query{container-type:inline-size}
 .tools,.tools form,.refine,.actions,.applied,.applied span{display:flex;align-items:center}
 .tools{gap:10px}
 .entry-count{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
 @container(min-width:700px){
  .entry-count{position:static;height:auto;width:auto;clip-path:none;font-size:16px;font-weight:660;margin-right:auto}
  .tools form{max-width:420px}
 }
 .tools form,.refine{border-radius:var(--radius-md);height:46px}
 .tools form{flex:1;min-width:0;background:var(--paper);color:var(--muted);padding-left:13px;gap:9px;border:1px solid transparent}
 .tools form:focus-within{background:var(--surface)}
 .tools form :global(svg),.applied :global(svg){flex:none}
 .tools input{flex:1;width:0;min-width:0;padding:0;height:44px;border:none;font-size:16px;background:none;color:var(--ink);outline:none}
 .tools input::placeholder{color:var(--muted);font-size:14px;opacity:1}
 .tools input::-webkit-search-cancel-button{appearance:none}
 .tools form button{display:grid;place-items:center;width:44px;height:44px}
 .refine{flex:none;gap:7px;padding:0 14px;border:1px solid var(--line);background:var(--surface);color:var(--brand-deep);font-size:14px;font-weight:700;transition:background var(--duration) var(--ease-out),color var(--duration) var(--ease-out)}
 .refine[aria-expanded=true]{background:var(--brand);color:var(--white);border-color:var(--brand)}
 .refine span{font-size:12px;min-width:20px;line-height:20px;background:var(--brand-soft);color:var(--brand-deep);border-radius:12px}
 .disclosure{display:grid;grid-template-rows:0fr;opacity:0;transition:grid-template-rows var(--motion-layout) var(--ease-out),opacity var(--duration) var(--ease-out)}
 .disclosure.expanded{grid-template-rows:1fr;opacity:1}
 .disclosure>div{min-height:0;overflow:clip}
 .criteria{padding:14px 0 12px;border-bottom:1px solid var(--line)}
 .dates{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-bottom:8px}
 .dates :global(.picker-field){display:grid;gap:5px;font-weight:620;min-width:0}
 .dates :global(.picker-field .picker-trigger){border:1px solid var(--line);font-size:14px;min-width:0;font-weight:570;background:var(--paper)}
 .criteria :global(.choice-field){display:grid;grid-template-columns:auto minmax(0,1fr);align-items:center;gap:16px;border-bottom:1px solid var(--line);min-height:49px;font-weight:620}
 .criteria :global(.choice-trigger){justify-content:flex-end;text-align:right;border:none;font-weight:520;gap:10px;padding:6px 4px;color:var(--brand-deep)}
 .criteria :global(.choice-trigger[aria-expanded=true]){background:var(--brand-soft)}
 .criteria :global(button:focus-visible){outline-offset:-2px}
 .actions{justify-content:space-between;gap:12px;margin-top:13px}
 .actions button,.applied button{min-height:44px;font-size:14px}
 .actions .link{padding-inline:4px}
 .actions .primary{padding-inline:28px}
 .criteria [role=alert]{color:var(--critical);font-size:13px}
 .applied{flex-wrap:wrap;gap:0 6px;padding-top:5px}
 .applied button{font-size:13px;max-width:100%;text-align:left}
 .applied span{padding:6px 10px;border-radius:8px;gap:8px;color:var(--brand-deep);background:var(--brand-soft);font-weight:620;overflow-wrap:anywhere}
 @container(max-width:335px){
  .tools{gap:6px}.refine{padding-inline:9px;gap:5px}.tools form{padding-left:8px;gap:6px}
  .dates :global(.picker-field .picker-trigger){font-size:13px;padding:5px 6px}
 }
 @container(min-width:720px){
  .criteria{display:grid;grid-template-columns:2fr repeat(3,1.15fr);gap:12px;align-items:start;padding-top:18px}
  .criteria :global(.choice-field){display:grid;grid-template-columns:1fr;border:0;gap:5px;min-width:0}
  .criteria :global(.choice-trigger){padding-inline:10px;justify-content:space-between;text-align:left;background:var(--paper);border:1px solid var(--line)}
  .actions,.criteria [role=alert]{grid-column:1/-1;justify-content:flex-end;margin:0;gap:22px}
  .criteria [role=alert]{grid-row:2}
  .dates{margin:0}
 }
 @media(prefers-reduced-motion:reduce){.disclosure,.refine{transition:none}}
</style>
