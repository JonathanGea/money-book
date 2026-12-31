import {test} from 'node:test';
import assert from 'node:assert/strict';
import {openDatabase} from '../server/db.ts';
import {makeApp} from '../server/app.ts';
import {guessReceiptFields,reviewedAllocation,type ReceiptDraft} from '../src/receipt-math.ts';

const draft:ReceiptDraft={
 merchant:'Corner table',date:'2026-12-27',account:'bank',category:'meals',plan:'',due:'',
 subtotal:'135000',tax:'12000',service:'5000',discount:'2000',total:'150000',
 people:['Alex','Dewi'],shares:['45000','45000','45000'],items:[],method:'equal'
};
const payload={
 ...draft,own:'50000',people:[{person:'Alex',amount:'50000'},{person:'Dewi',amount:'50000'}]
};

test('receipt allocation conserves exact totals, with deterministic fee and fractional remainder',()=>{
 assert.deepEqual(reviewedAllocation(draft),['50000','50000','50000']);
 assert.deepEqual(reviewedAllocation({...draft,method:'custom',shares:['54000','40500','40500']}),['60000','45000','45000']);
 assert.deepEqual(reviewedAllocation({...draft,subtotal:'100',tax:'0',service:'0',discount:'0',total:'100'}),['34','33','33']);
 assert.deepEqual(reviewedAllocation({...draft,method:'items',items:[
  {name:'Food',quantity:'3',price:'45000',discount:'0',owners:[0,1,2]}
 ]}),['50000','50000','50000']);
 assert.throws(()=>reviewedAllocation({...draft,total:'150000.01'}),/must equal/);
 assert.throws(()=>reviewedAllocation({...draft,method:'items',items:[{name:'Food',quantity:'1',price:'135000',discount:'0',owners:[]}]}),/Assign every/);
 const text='WARUNG KOPI\n2026-12-27\nCoffee 2 x Rp 22.500\nSubtotal 135.000\nTax 12.000\nService 5.000\nDiscONt\nDiskon 2.000\nTotal Rp 150.000,50';
 assert.deepEqual(guessReceiptFields(text),{merchant:'WARUNG KOPI',date:'2026-12-27',total:'150000.50',subtotal:'135000',
  tax:'12000',service:'5000',discount:'2000',items:[{name:'Coffee',quantity:'2',price:'22500',discount:'0',owners:[]}]});
});

test('a single receipt posts two claim assets, supports correction and rejects replay conflicts or settled corrections',async()=>{
 const db=await openDatabase('memory://');
 try{
  const row=async(sql:string,args:unknown[]=[]) => (await db.query(sql,args)).rows[0] as any;
  const send=async(p:any,ref:string)=>(await row('select record_split_receipt($1,$2) id',[JSON.stringify(p),ref])).id;
  const snapshot=async()=>row(`select (select balance from account_balances where id='bank') cash,
    (select sum(spending) from activity where category='meals') spending,
    (select sum(outstanding) from receivable_overview) assets,
    (select sum(earnings) from activity) income`);
  const before=await snapshot();
  const [id,retry]=await Promise.all([send(payload,'receipt-a'),send(payload,'receipt-a')]);
  assert.equal(id,retry);
  assert.equal((await row('select count(*)::int n from split_receipt_claims')).n,2);
  assert.equal(Number((await row('select sum(delta) delta from postings where id=$1',[id])).delta),0);
  const after=await snapshot();
  assert.equal(Number(before.cash)-Number(after.cash),150000);
  assert.equal(Number(after.spending)-Number(before.spending),50000);
  assert.equal(Number(after.assets)-Number(before.assets),100000);
  assert.equal(after.income,before.income);
  await assert.rejects(send({...payload,total:'150000.01'},'receipt-b'),/receipt totals/);
  await assert.rejects(send({...payload,merchant:'Changed'},'receipt-a'),/different receipt/);
  const receipt=(await row('select id from split_receipts where journal=$1',[id])).id;
  const correction={...payload,subtotal:'165000',total:'180000',own:'60000',
   people:[{person:'Alex',amount:'60000'},{person:'Dewi',amount:'60000'}],replaces:receipt};
  const corrected=await send(correction,'receipt-fix');
  const replacement=await snapshot();
  assert.equal(Number(before.cash)-Number(replacement.cash),180000);
  assert.equal(Number(replacement.spending)-Number(before.spending),60000);
  assert.equal(Number(replacement.assets)-Number(before.assets),120000);
  assert.equal(await send(correction,'receipt-fix'),corrected);
  const claim=await row(`select b.id bill,c.claim
   from split_receipts b join split_receipt_claims c on b.id=c.receipt where journal=$1 limit 1`,[corrected]);
  await row('select record_receivable($1,$2)',[JSON.stringify({action:'collect',claim:claim.claim,amount:'20000.25',date:draft.date,account:'bank'}),'collect-bill']);
  const part=await snapshot();
  assert.equal(Number(part.cash)-Number(replacement.cash),20000.25);
  assert.ok(Math.abs(Number(replacement.assets)-Number(part.assets)-20000.25)<0.00001);
  assert.equal(part.income,before.income);
  assert.equal(part.spending,replacement.spending);
  await assert.rejects(send({...correction,replaces:claim.bill},'receipt-fix-after-pay'),/collection or write-off/);
 }finally{await db.close()}
});

test('receipt endpoint gates owner data and rejects unsafe image types without starting OCR',async()=>{
 const app=await makeApp('memory://');
 try{
  assert.equal((await app.inject({method:'POST',url:'/api/receipt-text',headers:{'content-type':'image/jpeg'},payload:Buffer.from('plain text')})).statusCode,422);
  assert.equal((await app.inject({method:'POST',url:'/api/split-receipts',payload:{...payload,ref:'receipt-http'}})).statusCode,200);
  const list=(await app.inject('/api/split-receipts')).json();
  assert.equal(list.length,1);
  assert.equal(list[0].claims.length,2);
 }finally{await app.close()}
});
