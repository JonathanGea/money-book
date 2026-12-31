<script lang="ts">
 import {onMount} from 'svelte';
 import PocketArt from './PocketArt.svelte';
 const poses={loading:'ledger',empty:'empty',filtered:'empty',hint:'ledger',schedule:'calendar',alert:'worry',error:'worry',success:'celebrate',milestone:'celebrate',split:'split'} as const;
 let {kind,title='',message='',label='',action,full=false}:{
  kind:keyof typeof poses,title?:string,message?:string,label?:string,action?:()=>void,full?:boolean
 }=$props();
 let elapsed=$state(false);
 onMount(()=>{
  if(kind!=='loading')return;
  const timer=setTimeout(()=>elapsed=true,220);
  return ()=>clearTimeout(timer);
 });
 const role=$derived(kind==='error'?'alert':['loading','filtered','success','split'].includes(kind)?'status':undefined);
</script>
{#if kind!=='loading'||elapsed}
 <div class={['nata-state',{full}]} data-nata={kind}>
  <div class="content-state" {role}>
   <div class={['art',{'loading-nata':full}]}><PocketArt pose={poses[kind]} eager/></div>
   <div class="copy">{#if title}<strong>{title}</strong>{/if}{#if message}<span>{message}</span>{/if}</div>
  </div>
  {#if label&&action}<button type="button" class="link" onclick={action}>{label}<span aria-hidden="true"> →</span></button>{/if}
 </div>
{/if}
<style>
 .nata-state{--size:52px;--nata-height:var(--size);margin:10px 0;min-width:0;text-align:left}
 .content-state{display:flex;gap:12px;align-items:center;overflow-wrap:anywhere}
 .art{flex:none;width:var(--size);height:var(--size);display:grid;align-content:center}
 .copy{min-width:0;font-size:13px;line-height:1.45;color:var(--muted)}
 strong{display:block;font-size:14px;font-weight:680;color:var(--ink);margin-bottom:2px}
 .nata-state button{margin-left:calc(var(--size) + 12px);min-height:44px;font-size:14px;white-space:normal;text-align:left}
 [data-nata=filtered],[data-nata=empty]{--size:72px;margin:16px 0}
 [data-nata=milestone] strong{color:var(--brand)}
 [data-nata=alert] strong,[data-nata=error] strong,[data-nata=error] .copy{color:var(--warning)}
 .full{--size:clamp(92px,26vw,124px);max-width:470px;margin:clamp(40px,12vh,124px) auto 0}
 .full .content-state{justify-content:center;gap:18px}
 .full strong{font:650 clamp(18px,4.7vw,22px) var(--font-display);color:var(--brand-deep)}
 @media(prefers-reduced-motion:no-preference){
  [data-nata=loading] .art{animation:read-ledger 1.1s ease-in-out 2}
  [data-nata=milestone] .art{animation:milestone .5s ease-out}
  @keyframes read-ledger{50%{transform:translateY(-3px) rotate(-2deg)}}
  @keyframes milestone{45%{transform:translateY(-5px) rotate(3deg)}}
 }
</style>
