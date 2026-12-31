<script lang="ts">
 import NataState from './NataState.svelte';
 import {untrack} from 'svelte';
 import Choice from './Choice.svelte';
 import PeriodPicker from './PeriodPicker.svelte';
 import PocketArt from './PocketArt.svelte';
 import Icon from './Icon.svelte';
 import {guessReceiptFields,reviewedAllocation,type ReceiptDraft,type ReceiptItem} from './receipt-math';
 type Option={value:string,label:string,icon?:string};
 let {draft:persisted=$bindable(),accounts,categories,plans,today,money,onSaved,onReturn}:{
  draft:ReceiptDraft,accounts:Option[],categories:Option[],plans:Option[],today:string,money:(value:unknown)=>string,
  onSaved:()=>void,onReturn:()=>void
 }=$props();
 let draft=$state(untrack(()=>structuredClone(persisted)));
 $effect(()=>{persisted=$state.snapshot(draft)});
 let photo=$state(''),scanText=$state(''),scanBusy=$state(false),scanError=$state(''),error=$state(''),saving=$state(false);
 let ref=crypto.randomUUID();
 let scan=0;
 let inferred=$derived(guessReceiptFields(scanText));
 let allocation=$derived.by(()=>{
  try{return {shares:reviewedAllocation(draft),error:''}}
  catch(e){return {shares:[] as string[],error:(e as Error).message}}
 });
 $effect(()=>()=>{if(photo)URL.revokeObjectURL(photo)});
 function addItem(){
  const item:ReceiptItem={name:'',quantity:'1',price:'',discount:'0',owners:[]};
  draft.items=[...draft.items,item];
 }
 function addPerson(){
  draft.people=[...draft.people,''];draft.shares=[...draft.shares,'0'];
 }
 function dropPerson(index:number){
  draft.people=draft.people.filter((_,i)=>i!==index);
  draft.shares=draft.shares.filter((_,i)=>i!==index+1);
  draft.items=draft.items.map(item=>({...item,owners:item.owners.filter(owner=>owner!==index+1).map(owner=>owner>index+1?owner-1:owner)}));
 }
 async function scanPhoto(event:Event){
  const file=(event.currentTarget as HTMLInputElement).files?.[0];
  if(!file)return;
  const id=++scan;scanBusy=false;scanText='';scanError='';
  if(!['image/jpeg','image/png'].includes(file.type)||file.size>5*1024*1024){
   scanError='Choose a JPEG or PNG up to 5 MB, or enter the receipt manually.';return;
  }
  photo=URL.createObjectURL(file);scanBusy=true;
  try{
   const response=await fetch('/api/receipt-text',{method:'POST',headers:{'Content-Type':file.type},body:file});
   const result=await response.json();
   if(id!==scan)return;
   if(!response.ok)throw new Error(result.error??'Text scan failed');
   scanText=result.text;
   if(!scanText)scanError='No readable text found. You can still enter the receipt manually.';
  }catch(e){if(id===scan)scanError=(e as Error).message}
  finally{if(id===scan)scanBusy=false}
 }
 function useSuggestion(){
  if(inferred.merchant&&!draft.merchant)draft.merchant=inferred.merchant;
  if(inferred.total&&!draft.total)draft.total=inferred.total;
  if(inferred.subtotal&&!draft.subtotal)draft.subtotal=inferred.subtotal;
  if(inferred.tax&&draft.tax==='0')draft.tax=inferred.tax;
  if(inferred.service&&draft.service==='0')draft.service=inferred.service;
  if(inferred.discount&&draft.discount==='0')draft.discount=inferred.discount;
  if(inferred.items.length&&!draft.items.length)draft.items=inferred.items;
  if(inferred.date)draft.date=inferred.date;
  if(!draft.category){
   const context=scanText.toLowerCase();
   const search=/kopi|coffee|espresso|latte/.test(context)?'coffee':/meal|restaurant|makan|nasi/.test(context)?'meals':null;
   if(search)draft.category=categories.find(c=>c.label.toLowerCase().endsWith(search))?.value??'';
  }
 }
 async function submit(event:SubmitEvent){
  event.preventDefault();if(saving)return;
  error='';
  try{
   if(!draft.account||!draft.category||!draft.date||!draft.merchant.trim())throw new Error('Enter the merchant and date, and choose an account and category.');
   const shares=reviewedAllocation(draft);
   const names=draft.people.map(person=>person.trim());
   if(names.some(name=>!name)||new Set(names.map(name=>name.toLowerCase())).size!==names.length)throw new Error('Enter a different name for each person.');
   if(shares.slice(1).some(amount=>amount==='0'))throw new Error('Each participant must have a positive share. Remove anyone who owes nothing.');
   const {people,shares:baseShares,...fields}=draft;
   saving=true;
   const response=await fetch('/api/split-receipts',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
    ...fields,bases:baseShares,ref,own:shares[0],people:names.map((person,index)=>({person,amount:shares[index+1]}))
   })});
   const result=await response.json();
   if(!response.ok||result.error)throw new Error(result.error??'Could not record the receipt');
   ref=crypto.randomUUID();
   onSaved();
  }catch(e){error=(e as Error).message}
  finally{saving=false}
 }
</script>

<form class="receipt-form" onsubmit={submit}>
 <div class="receipt-column">
 <div class="receipt-intro"><div><h2 class={draft.replaces?'':'sr-only'}>{draft.replaces?'Correct receipt':'Split a receipt'}</h2><p>Masukkan struk sekali. Bagianmu dicatat sebagai belanja dan bagian teman sebagai piutang.</p></div>{#if !scanBusy&&!scanError&&!saving&&!error}<PocketArt pose="split"/>{/if}</div>
 <fieldset class="receipt-scan">
  <legend class="sr-only">Receipt photo</legend>
  <label class="photo-zone"><Icon name="receipt" size={24}/><span>Choose a photo<small>JPEG or PNG · Optional</small></span><input type="file" accept="image/jpeg,image/png" capture="environment" onchange={scanPhoto}/></label>
  {#if photo}<img class="receipt-photo" src={photo} alt="Receipt for review"/>{/if}
  {#if scanBusy}<NataState kind="loading" title="Reading receipt…" message="Periksa hasilnya sebelum menyimpan."/>{/if}
  {#if scanError}<NataState kind="error" message={scanError}/>{/if}
  {#if scanText}<details open>
   <summary>Scanned text</summary><pre>{scanText}</pre>
   {#if inferred.merchant||inferred.total||inferred.date}<button type="button" class="quiet" onclick={useSuggestion}>Use detected fields</button>{/if}
   <p class="sub">Check every field before saving. The photo stays out of the ledger.</p>
  </details>{/if}
 </fieldset>
 <fieldset>
  <legend>Receipt details</legend>
  <div class="receipt-grid">
   <label>Merchant<input required maxlength="120" bind:value={draft.merchant}/></label>
   <PeriodPicker label="Transaction date" {today} bind:value={draft.date} required/>
   <Choice label="Paid from" bind:value={draft.account} options={accounts}/>
   <Choice label="Expense category" bind:value={draft.category} options={categories}/>
   <Choice label="Event or annual plan" bind:value={draft.plan} options={[{value:'',label:'Routine spending'},...plans]}/>
   <PeriodPicker label="Reimbursement due" {today} bind:value={draft.due}/>
   <label>Subtotal (IDR)<input required inputmode="decimal" bind:value={draft.subtotal}/></label>
   <label>Receipt discount (IDR)<input required inputmode="decimal" bind:value={draft.discount}/></label>
   <label>Tax (IDR)<input required inputmode="decimal" bind:value={draft.tax}/></label>
   <label>Service (IDR)<input required inputmode="decimal" bind:value={draft.service}/></label>
   <label>Total printed (IDR)<input required inputmode="decimal" bind:value={draft.total}/></label>
  </div>
 </fieldset>
 </div>
 <div class="receipt-column">
 <fieldset class="receipt-members">
  <legend>People and split</legend>
  <div class="receipt-people">
   {#each draft.people as _,index}
    <label>Person {index+1}<input required maxlength="120" bind:value={draft.people[index]}/></label>
    {#if draft.people.length>1}<button type="button" class="quiet" aria-label={'Remove person '+(index+1)} onclick={()=>dropPerson(index)}>Remove</button>{/if}
   {/each}
  </div>
  <button class="quiet" type="button" disabled={draft.people.length>=20} onclick={addPerson}><Icon name="add" size={18}/> Add person</button>
  <fieldset class="radio-options compact"><legend>Split method</legend>
   {#each [['equal','Equal'],['items','By item'],['custom','Custom subtotal']] as [value,title]}
    <label><input type="radio" name="split-method" value={value} bind:group={draft.method}/><span>{title}</span></label>
   {/each}
  </fieldset>
  {#if draft.method==='custom'}<div class="receipt-grid">
   {#each ['My share',...draft.people] as name,index}
    <label>{name||'Person '+index} subtotal (IDR)<input inputmode="decimal" required bind:value={draft.shares[index]}/></label>
   {/each}
  </div>{/if}
 </fieldset>
 <fieldset>
  <legend>Reviewed items {draft.method==='items'?'':'(optional)'}</legend>
  {#each draft.items as item,index}
   <fieldset class="receipt-item">
    <legend>Item {index+1}</legend>
    <div class="receipt-grid">
     <label>Name<input required maxlength="120" bind:value={item.name}/></label>
     <label>Quantity<input required inputmode="decimal" bind:value={item.quantity}/></label>
     <label>Unit price (IDR)<input required inputmode="decimal" bind:value={item.price}/></label>
     <label>Item discount (IDR)<input required inputmode="decimal" bind:value={item.discount}/></label>
    </div>
    {#if draft.method==='items'}<fieldset class="radio-options compact"><legend>Share this item with</legend>
     {#each ['Me',...draft.people] as name,owner}<label><input type="checkbox" value={owner} bind:group={item.owners}/><span>{name||'Person '+owner}</span></label>{/each}
    </fieldset>{/if}
    <button type="button" class="quiet" onclick={()=>draft.items=draft.items.filter((_,i)=>i!==index)}>Remove item {index+1}</button>
   </fieldset>
  {/each}
  <button class="quiet" type="button" disabled={draft.items.length>=50} onclick={addItem}><Icon name="add" size={18}/> Add item</button>
 </fieldset>
 <section class="receipt-review" aria-label="Review shares">
  <h2>Review shares</h2>
  {#if allocation.shares.length}<dl>
   {#each allocation.shares as amount,index}
    <div><dt>{index===0?'Personal expense':draft.people[index-1]||'Person '+index}</dt><dd>{money(amount)}</dd></div>
   {/each}
  </dl>{:else}<p class="sub">{!draft.subtotal||!draft.total?'Isi subtotal dan total struk untuk melihat pembagian biaya.':allocation.error}</p>{/if}
 </section>
 {#if error}<NataState kind="error" message={error}/>{/if}
 {#if saving}<NataState kind="split" title="Recording split…" message="Menyimpan belanja dan piutang dalam satu transaksi."/>{/if}
 <div class="receipt-actions"><button type="button" class="quiet" disabled={saving} onclick={onReturn}>Back to receivables</button><button class="primary" disabled={saving}>{saving?'Recording…':'Record split receipt'}</button></div>
 </div>
</form>
