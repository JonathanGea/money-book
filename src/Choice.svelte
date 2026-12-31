<script lang="ts">
 import Icon from './Icon.svelte';
 import {tick} from 'svelte';
 type Option={value:string|number,label:string,icon?:string};
 let {label,options,value=$bindable(''),placeholder='Choose…',disabled=false,onchange}:{
  label:string,options:Option[],value?:string|number,placeholder?:string,disabled?:boolean,onchange?:(value:string|number)=>void
 }=$props();
 const id=$props.id();
 let trigger:HTMLButtonElement;
 let popup:HTMLDivElement;
 let expanded=$state(false),left=$state(0),top=$state(0),width=$state(0),limit=$state(0);
 let search=$state('');
 let visible=$derived(options.filter(option=>option.label.toLowerCase().includes(search.trim().toLowerCase())));
 let selection=$derived(options.find(option=>String(option.value)===String(value)));
 function position(){
  const rect=trigger.getBoundingClientRect();
  const viewport=window.visualViewport;
  const start=viewport?.offsetTop??0;
  const end=start+(viewport?.height??innerHeight);
  const below=Math.max(0,end-rect.bottom-14);
  const above=Math.max(0,rect.top-start-14);
  width=Math.min(Math.max(rect.width,220),420,innerWidth-16);
  left=Math.max(8,Math.min(rect.left,innerWidth-width-8));
  const openAbove=below<Math.min(280,popup.scrollHeight+2)&&above>below;
  limit=Math.min(320,openAbove?above:below);
  top=openAbove?Math.max(start+8,rect.top-Math.min(limit,popup.scrollHeight+2)-6):rect.bottom+6;
 }
 async function open(){
  if(expanded){dismiss();return}
  search='';popup.showPopover();expanded=true;
  await tick();position();
  (popup.querySelector('input')??popup.querySelector<HTMLElement>('[aria-selected=true]')??popup.querySelector<HTMLElement>('button'))?.focus({preventScroll:true});
 }
 function dismiss(){expanded=false;popup.hidePopover();trigger.focus({preventScroll:true})}
 function choose(option:Option){value=option.value;onchange?.(option.value);dismiss()}
 function navigate(event:KeyboardEvent){
  if(event.key==='Escape'){event.preventDefault();event.stopPropagation();dismiss();return}
  if(!['ArrowDown','ArrowUp','Home','End'].includes(event.key))return;
  if(event.target instanceof HTMLInputElement&&['Home','End'].includes(event.key))return;
  const choices=Array.from(popup.querySelectorAll('button'));
  const index=choices.indexOf(document.activeElement as HTMLButtonElement);
  if(!choices.length)return;
  event.preventDefault();
  const next=event.key==='Home' ? 0 : event.key==='End' ? choices.length-1 :
   index<0 ? (event.key==='ArrowDown'?0:choices.length-1) : Math.max(0,Math.min(choices.length-1,index+(event.key==='ArrowDown'?1:-1)));
  choices[next]?.focus();
 }
</script>

<div class="choice-field">
 <span id={id+'-label'}>{label}</span>
 <button type="button" class="choice-trigger" role="combobox" {disabled} aria-labelledby={id+'-label '+id+'-value'}
  aria-controls={id+'-list'} aria-expanded={expanded} bind:this={trigger} onclick={open}
  onkeydown={event=>{if(event.key==='ArrowDown'||event.key==='ArrowUp'){event.preventDefault();open()}}}>
  <span class="choice-label" id={id+'-value'}>{#if selection?.icon}<Icon name={selection.icon} size={18}/>{/if}{selection?.label??placeholder}</span><Icon name="chevron" size={16}/>
 </button>
 <div class="choice-popover" popover="auto" inert={!expanded} bind:this={popup} style:left={left+'px'} style:top={top+'px'} style:width={width+'px'} style:max-height={limit+'px'}
  ontoggle={event=>{expanded=event.newState==='open'}} onkeydown={navigate} role="group" aria-labelledby={id+'-label'}>
  {#if options.length>10}<input class="choice-search" aria-label={'Search '+label.toLowerCase()} placeholder="Search options" bind:value={search}/>{/if}
  <div role="listbox" id={id+'-list'} aria-labelledby={id+'-label'}>
   {#each visible as option (option.value)}
    <button role="option" type="button" aria-selected={String(option.value)===String(value)} data-value={option.value} onclick={()=>choose(option)}>{#if option.icon}<Icon name={option.icon} size={18}/>{/if}{option.label}</button>
   {:else}<p role="status">No matching options</p>{/each}
  </div>
 </div>
</div>
<svelte:window onresize={()=>{if(expanded)position()}} onscroll={()=>{if(expanded)position()}}/>
