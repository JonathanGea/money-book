<script lang="ts">
 import {tick} from 'svelte';
 import {amountPattern, appendAmount, calculateAmount} from './amount-keypad';
 import type {AmountOperator} from './amount-keypad';

 let {label, value = $bindable('')}:{label:string,value?:string}=$props();
 let field:HTMLInputElement;
 let panel=$state<HTMLElement>();
 let expanded=$state(false);
 let operator=$state<AmountOperator|null>(null);
 let right=$state('');
 let error=$state('');
 let ignoreFocus=false;
 const idr=new Intl.NumberFormat('id-ID');

 const keys=[
  {text:'1'}, {text:'2'}, {text:'3'}, {text:'÷',action:'Divide'},
  {text:'4'}, {text:'5'}, {text:'6'}, {text:'×',action:'Multiply'},
  {text:'7'}, {text:'8'}, {text:'9'}, {text:'−',action:'Subtract'},
  {text:'0'}, {text:'000',action:'Three zeros'}, {text:'⌫',action:'Backspace'}, {text:'+',action:'Add'}
 ];
 const hardware:Record<string,AmountOperator>={'+':'+','-':'−','*':'×','/':'÷'};
 const display=$derived(operator ? right : value);
 const separator=(text:string)=> {
  const [whole,frac]=text.split('.');
  return 'Rp '+idr.format(BigInt(whole||'0'))+(frac===undefined?'':','+frac);
 };

 async function show(){
  if(ignoreFocus||expanded)return;
  expanded=true;
  await tick();
  panel?.scrollIntoView({block:'nearest'});
 }
 function commit(){
  if(!operator){
   if(value.endsWith('.'))value=value.slice(0,-1);
   return true;
  }
  try{
   value=calculateAmount(value,operator,right);
   operator=null;right='';error='';
   field.setCustomValidity('');
   return true;
  }catch(e){error=(e as Error).message;field.setCustomValidity(error);return false}
 }
 function close(restoreFocus:boolean){
  if(restoreFocus){
   ignoreFocus=true;
   field.focus({preventScroll:true});
   ignoreFocus=false;
  }
  expanded=false;
 }
 function reset(){
  value=''; right='';operator=null;error='';
  field.setCustomValidity('');
 }
 function update(text:string){
  if(text&&!amountPattern.test(text))return;
  if(operator)right=text;
  else value=text;
  error='';
  field.setCustomValidity(operator?'Selesaikan hitungan dengan tombol Done.':'');
 }
 function press(key:string){
  if(['+','−','×','÷'].includes(key)){
   if(operator&&right&&!commit())return;
   if(!value)value='0';
   operator=key as AmountOperator;
   field.setCustomValidity('Selesaikan hitungan dengan tombol Done.');
   error='';
  }else if(key==='⌫'){
   if(operator&&!right){operator=null;field.setCustomValidity('');error='';return}
   update(display.slice(0,-1));
  }else update(appendAmount(display,key));
 }
 function handleKey(event:KeyboardEvent){
  if(event.key==='Escape'&&expanded){
   event.preventDefault();event.stopPropagation();
   operator=null;right='';error='';field.setCustomValidity('');
   close(true);
  }else if(event.key==='Enter'&&expanded&&event.target===field){
   event.preventDefault();
   if(commit())close(true);
  }else if(event.target===field && Object.hasOwn(hardware,event.key)){
   event.preventDefault();
   void show();
   press(hardware[event.key]);
  }
 }
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions (Escape delegates from the input and keypad buttons.) -->
<div class="amount-keypad" role="group" aria-label="Amount entry" onkeydown={handleKey} onfocusout={e=>{
 if(expanded&&e.relatedTarget instanceof Node&&!e.currentTarget.contains(e.relatedTarget)&&!operator)close(false);
}}>
 <label class="amount-entry">{label}
  <input bind:this={field} value={display} inputmode="none" placeholder="0"
   required pattern={'[0-9]{1,18}([.][0-9]{1,12})?'} autocomplete="off"
   onfocus={show} onclick={show} oninput={e=>{
    update(e.currentTarget.value.replace(',','.'));
    e.currentTarget.value=operator?right:value;
   }}>
 </label>
 {#if expanded}
  <section class="pad" aria-label="Amount keypad" bind:this={panel}>
   <div class="pad-header">
    <output aria-label="Amount preview">{#if operator}<small>{separator(value)} {operator}</small>{/if}
     <strong>{separator(display)}</strong>
    </output>
    <button type="button" class="link clear" onclick={reset}>Clear</button>
   </div>
   <div class="keys">
    {#each keys as key}
     <button type="button" class={{operator:['+','−','×','÷'].includes(key.text)}}
      aria-label={key.action??key.text} onclick={()=>press(key.text)}>{key.text}</button>
    {/each}
   </div>
   {#if error}<p class="pad-error" role="alert">{error}</p>{/if}
   <div class="pad-footer">
    <button type="button" class="quiet" aria-label="Decimal comma" onclick={()=>press('.')}>,</button>
    <button type="button" class="primary" onclick={()=>{if(commit())close(true)}}>Done</button>
   </div>
  </section>
 {/if}
</div>

<style>
 .pad{
  margin-top:8px;padding:10px;border:1px solid var(--line);border-radius:var(--radius-md);
  background:var(--surface);color:var(--ink);scroll-margin-block:12px
 }
 .pad-header,.pad-footer{display:flex;align-items:center;gap:8px}
 .pad-header{justify-content:space-between;padding:0 4px 8px}
 output{min-width:0;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
 output small{display:block;color:var(--muted);font-size:12px}
 output strong{font-size:20px;font-weight:700;color:var(--brand-deep)}
 .keys{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:6px}
 .keys button{
  min-height:44px;border:1px solid var(--line);border-radius:12px;background:var(--paper);
  font-size:20px;font-weight:650;font-variant-numeric:tabular-nums;touch-action:manipulation
 }
 .keys .operator{background:var(--brand-soft);color:var(--brand-deep)}
 .keys button:active{background:var(--brand-soft)}
 .clear,.pad-footer button{min-height:44px}
 .pad-footer{margin-top:8px}
 .pad-footer .quiet{min-width:54px;font-size:20px}
 .pad-footer .primary{flex:1}
 .pad-error{margin:8px 0 0;font-size:13px;color:var(--warning)}
</style>
