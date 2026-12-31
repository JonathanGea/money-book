<script lang="ts">
 import {tick} from 'svelte';
 import Icon from './Icon.svelte';
 let {value=$bindable(''),mode='day',label,today='',required=false,onchange,minYear=1900,maxYear=2200}:{
  value?:string,mode?:'day'|'month'|'year',label:string,today?:string,required?:boolean,onchange?:()=>void,minYear?:number,maxYear?:number
 }=$props();
 let dialog:HTMLDivElement;
 let trigger:HTMLButtonElement;
 let year=$state(2027),month=$state(0),yearMode=$state(false),expanded=$state(false);
 let yearStart=$state(2020);
 function showYears(){yearStart=Math.max(minYear,Math.floor(year/12)*12);yearMode=true}
 let left=$state(0),top=$state(0);
 const months=Array.from({length:12},(_,i)=>new Intl.DateTimeFormat('en',{month:'short',timeZone:'UTC'}).format(new Date(Date.UTC(2027,i,1))));
 const iso=(y:number,m:number,d=1)=>String(y)+'-'+String(m+1).padStart(2,'0')+'-'+String(d).padStart(2,'0');
 const now=()=>today||new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Jakarta'}).format(new Date());
 let display=$derived(value?(mode==='year'?value:new Intl.DateTimeFormat('en',{month:mode==='month'?'long':'short',year:'numeric',...(mode==='day'?{day:'numeric'}:{}),timeZone:'UTC'}).format(new Date(value+(mode==='month'?'-01':'')+'T00:00:00Z'))):'Choose '+(mode==='day'?'date':mode));
 let first=$derived((new Date(Date.UTC(year,month,1)).getUTCDay()+6)%7);
 let days=$derived(new Date(Date.UTC(year,month+1,0)).getUTCDate());
 async function open(){
  const [y,m]=((value||now()).split('-').map(Number));
  year=Math.max(minYear,Math.min(maxYear,y));month=(m||1)-1;yearMode=false;if(mode==='year')showYears();
  const r=trigger.getBoundingClientRect();
  left=Math.max(8,Math.min(r.left,window.innerWidth-324));
  top=Math.max(8,Math.min(r.bottom+8,window.innerHeight-(mode==='day'?396:320)));
  if(expanded){dismiss();return}
  dialog.showPopover();expanded=true;
  await tick();
  (dialog.querySelector('.calendar-grid [aria-pressed=true]') as HTMLButtonElement|null)?.focus();
 }
 function dismiss(){expanded=false;dialog.hidePopover();trigger.focus({preventScroll:true})}
 function choose(v:string){value=v;dismiss();onchange?.()}
 function revise(delta:number){
  const next=new Date(Date.UTC(year,month+delta,1));
  const y=next.getUTCFullYear();
  if(y>=minYear&&y<=maxYear){year=y;month=next.getUTCMonth()}
 }
 function gridKeys(e:KeyboardEvent,columns:number){
  const steps:Record<string,number>={ArrowLeft:-1,ArrowRight:1,ArrowDown:columns,ArrowUp:-columns};
  if(!(e.key in steps))return;
  const controls=Array.from((e.currentTarget as HTMLElement).querySelectorAll('button'));
  const index=controls.indexOf(e.target as HTMLButtonElement);
  if(index<0)return;
  e.preventDefault();
  controls[Math.max(0,Math.min(controls.length-1,index+steps[e.key]))]?.focus();
 }
</script>
<div class="picker-field" class:period-field={mode==='month'}>
 {#if mode!=='month'}<span>{label}</span>{/if}
 <button class="picker-trigger" type="button" bind:this={trigger} aria-label={label} aria-haspopup="dialog" aria-expanded={expanded} data-value={value} onclick={open}>{#if mode==='month'}<span class="period-calendar-icon"><Icon name="calendar" size={16}/></span>{/if}<span>{display}</span><Icon name="chevron" size={13}/></button>
</div>
<div class="period-popover" popover="auto" aria-hidden={!expanded} inert={!expanded} role="dialog" bind:this={dialog} aria-label={'Choose '+label.toLowerCase()} style:left={left+'px'} style:top={top+'px'} ontoggle={(event)=>expanded=event.newState==='open'} onkeydown={(event)=>{if(event.key==='Escape'){event.stopPropagation();event.preventDefault();dismiss()}}}>
 <div class="picker-panel">
  <div class="picker-head"><strong>{label}</strong><button type="button" aria-label="Close calendar" onclick={dismiss}>×</button></div>
  {#if !yearMode}
   <div class="picker-head">
    <button type="button" aria-label={mode==='day'?'Previous calendar month':'Previous calendar year'} disabled={year<=minYear&&(mode==='month'||month===0)} onclick={()=>mode==='day'?revise(-1):year--}>‹</button>
    <button type="button" class="picker-caption" aria-label="Choose year" onclick={showYears}>{mode==='day'?months[month]+' ':''}{year}</button>
    <button type="button" aria-label={mode==='day'?'Next calendar month':'Next calendar year'} disabled={year>=maxYear&&(mode==='month'||month===11)} onclick={()=>mode==='day'?revise(1):year++}>›</button>
   </div>
  {/if}
  {#if yearMode}
   <div class="picker-head">
    <button type="button" aria-label="Earlier years" disabled={yearStart<=minYear} onclick={()=>yearStart=Math.max(minYear,yearStart-12)}>‹</button>
    <strong>Choose year</strong>
    <button type="button" aria-label="Later years" disabled={yearStart+11>=maxYear} onclick={()=>yearStart+=12}>›</button>
   </div>
   <div class="calendar-grid month-grid" role="group" aria-label="Years" onkeydown={(e)=>gridKeys(e,3)}>
    {#each Array.from({length:Math.min(12,maxYear-yearStart+1)},(_,i)=>yearStart+i) as item}
     <button type="button" aria-pressed={item===year} onclick={()=>{year=item;if(mode==='year')choose(String(item));else yearMode=false}}>{item}</button>
    {/each}
   </div>
   {#if mode!=='year'}<button type="button" class="quiet" onclick={()=>yearMode=false}>Back to calendar</button>{/if}
  {:else if mode==='month'}
   <div class="calendar-grid month-grid" role="group" aria-label="Months" onkeydown={(e)=>gridKeys(e,3)}>
    {#each months as name,i}{@const key=iso(year,i).slice(0,7)}<button type="button" aria-pressed={value===key} aria-current={key===now().slice(0,7)?'date':undefined} onclick={()=>choose(key)}>{name}</button>{/each}
   </div>
  {:else}
   <div class="calendar-grid day-grid" role="group" aria-label="Calendar days" onkeydown={(e)=>gridKeys(e,7)}>
    {#each ['M','T','W','T','F','S','S'] as weekday}<span aria-hidden="true">{weekday}</span>{/each}
    {#each Array(first) as _}<span></span>{/each}
    {#each Array(days) as _,i}{@const key=iso(year,month,i+1)}<button type="button" aria-label={key} aria-pressed={value===key} aria-current={key===now()?'date':undefined} onclick={()=>choose(key)}>{i+1}</button>{/each}
   </div>
  {/if}
  <div class="picker-actions">{#if mode!=='year'}<button type="button" class="quiet" onclick={()=>choose(mode==='month'?now().slice(0,7):now())}>{mode==='month'?'This month':'Today'}</button>{/if}{#if !required&&mode==='day'}<button type="button" class="quiet" onclick={()=>choose('')}>Clear</button>{/if}</div>
 </div>
</div>
