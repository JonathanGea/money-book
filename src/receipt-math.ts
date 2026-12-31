export type ReceiptItem={name:string,quantity:string,price:string,discount:string,owners:number[]};
export type ReceiptDraft={
 merchant:string,date:string,account:string,category:string,plan:string,due:string,
 subtotal:string,tax:string,service:string,discount:string,total:string,
 people:string[],shares:string[],items:ReceiptItem[],method:'equal'|'items'|'custom',replaces?:string
};
const SCALE=1_000_000_000_000n;

export function receiptUnits(value:string){
 const match=/^(\d{1,18})(?:\.(\d{1,12}))?$/.exec(value.trim());
 if(!match)throw new Error('Enter a nonnegative amount as digits with a decimal point.');
 return BigInt(match[1])*SCALE+BigInt((match[2]??'').padEnd(12,'0'));
}
export function receiptDecimal(amount:bigint){
 const fraction=String(amount%SCALE).padStart(12,'0').replace(/0+$/,'');
 return String(amount/SCALE)+(fraction?'.'+fraction:'');
}
function receiptTick(precision:number){return 10n**BigInt(12-precision)}
function precisionOf(value:string){return value.trim().split('.')[1]?.replace(/0+$/,'').length??0}
function allocated(amount:bigint,weights:bigint[],unit:bigint){
 const sum=weights.reduce((a,b)=>a+b,0n);
 if(amount===0n)return weights.map(()=>0n);
 if(sum<=0n)throw new Error('Give at least one person a share of the subtotal.');
 const units=amount/unit;
 const parts=weights.map((weight,index)=>({index,part:units*weight/sum,remainder:units*weight%sum}));
 const remaining=units-parts.reduce((total,p)=>total+p.part,0n);
 [...parts].sort((a,b)=>a.remainder===b.remainder?a.index-b.index:a.remainder>b.remainder?-1:1)
  .slice(0,Number(remaining)).forEach(p=>p.part++);
 return parts.map(p=>p.part*unit);
}
export function reviewedAllocation(draft:ReceiptDraft){
 const total=receiptUnits(draft.total),tax=receiptUnits(draft.tax),service=receiptUnits(draft.service),discount=receiptUnits(draft.discount);
 const subtotal=receiptUnits(draft.subtotal);
 const count=draft.people.length+1;
 const precision=Math.max(0,...[draft.total,draft.subtotal,draft.tax,draft.service,draft.discount,...draft.shares].map(precisionOf));
 let unit=receiptTick(Math.min(12,precision));
 if(subtotal+tax+service-discount!==total||total<=0n)throw new Error('Subtotal plus tax and service, less discount, must equal the receipt total.');
 const itemValues=draft.items.map(item=>{
  const quantity=receiptUnits(item.quantity),cost=receiptUnits(item.price),discount=receiptUnits(item.discount);
  const gross=cost*quantity;
  if(!item.name.trim()||quantity<=0n||gross%SCALE!==0n||gross/SCALE<discount)throw new Error('Check item names, quantity, price and discounts.');
  return gross/SCALE-discount;
 });
 if(itemValues.length&&itemValues.reduce((a,b)=>a+b,0n)!==subtotal)throw new Error('The sum of the reviewed items must equal the subtotal.');
 if(total%unit!==0n||itemValues.some(value=>value%unit!==0n))unit=1n;
 let shares:bigint[];
 if(draft.method==='equal') shares=allocated(total,Array(count).fill(1n),unit);
 else{
  let bases=Array<bigint>(count).fill(0n);
  if(draft.method==='custom'){
   bases=bases.map((_,index)=>receiptUnits(draft.shares[index]||'0'));
   if(bases.reduce((a,b)=>a+b,0n)!==subtotal)throw new Error('Custom shares must add up to the subtotal before tax, service and discount.');
  }else{
   if(!draft.items.length)throw new Error('Add reviewed items before choosing item split.');
   draft.items.forEach((item,index)=>{
    if(!item.owners.some(owner=>owner>=0&&owner<count))throw new Error('Assign every receipt item.');
    const parts=allocated(itemValues[index],bases.map((_,owner)=>item.owners.includes(owner)?1n:0n),unit);
    bases=bases.map((base,owner)=>base+parts[owner]);
   });
  }
  // Allocate the final total proportionally to reviewed pretax shares. Largest remainders
  // are resolved in display order, so the result is exact and repeatable.
  shares=allocated(total,bases,unit);
 }
 return shares.map(receiptDecimal);
}

export function guessReceiptFields(text:string){
 const lines=text.split(/\r?\n/).map(line=>line.trim()).filter(Boolean);
 const candidate=lines.find(line=>/[a-z]{3,}/i.test(line)&&line.length<=120);
 const normalize=(raw:string)=>{
  const number=raw.trim();
  if(number.includes(','))return number.replaceAll('.','').replace(',','.');
  return /^\d{1,3}(\.\d{3})+$/.test(number)?number.replaceAll('.',''):number;
 };
 const lookup=(prefix:RegExp)=>{
  const line=lines.findLast(line=>prefix.test(line));
  const raw=line?.match(/\d[\d.,]*\s*$/)?.[0];
  return raw?normalize(raw):'';
 };
 const date=lines.join(' ').match(/(?:^|\D)(20\d\d)-(0[1-9]|1[0-2])-([0-2]\d|3[01])(?:\D|$)/);
 const items=lines.flatMap(line=>{
  // Only suggest an item when both its quantity and per-unit price are explicit.
  const row=line.match(/^(\p{L}[^@]{0,100}?)\s+(\d+)\s*[x×]\s*(?:Rp\s*)?(\d[\d.,]*)$/iu);
  if(!row)return [];
  return [{name:row[1].trim(),quantity:row[2],price:normalize(row[3]),discount:'0',owners:[]}];
 });
 return {merchant:candidate??'',date:date?date.slice(1,4).join('-'):'',
  total:lookup(/^(?:grand\s+total|total(?:\s+bayar)?|amount\s+due)\s*[: ]/i),
  subtotal:lookup(/^sub[ -]?total\s*[: ]/i),tax:lookup(/^(?:tax|pajak|ppn|pb1)\b/i),
  service:lookup(/^(?:service|jasa)\b/i),discount:lookup(/^(?:discount|diskon|potongan)\b/i),items};
}
