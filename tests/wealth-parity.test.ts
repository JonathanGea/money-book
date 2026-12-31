import {test} from 'node:test';
import assert from 'node:assert/strict';
import {makeApp} from '../server/app.ts';

test('portfolio uses dated marks, known units, net proceeds and separate broker cash',async()=>{
 const app=await makeApp('memory://');
 try{
  const request=async(url:string,payload:any)=>app.inject({method:'POST',url,payload});
  const overview=async()=>(await app.inject('/api/overview')).json();
  const post=async(url:string,payload:any)=>{
   const r=await request(url,payload);
   assert.equal(r.statusCode,200,r.body);
   assert.ok(!r.json().error,r.body);
   return r.json();
  };
  const read=async()=>{
   const d=await overview(),asset=d.accounts.find(a=>a.name==='Test holding');
   return {today:d.today,asset,bank:d.accounts.find(a=>a.id==='bank'),value:d.valuations.find(v=>v.account===asset.id),
    result:d.investmentReturns.find(v=>v.account===asset.id),history:d.valuationHistory.filter(v=>v.account===asset.id)};
  };
  await post('/api/accounts',{name:'Test holding',kind:'investment',archived:false});
  const baseline=await read();
  const {today,asset}=baseline;
  const investment={date:today,from:'bank',to:asset.id,kind:'investment_buy',amount:'5000000',units:'50',fees:'5000'};
  const buy=await post('/api/transactions',{...investment,ref:'basis-buy'});
  assert.equal(Number((await read()).result.units),50);
  await post('/api/valuations',{account:asset.id,date:today,value:'3000000',units:'50',verified:false});
  const marked=await read();
  assert.equal(Number(marked.bank.balance)-Number(baseline.bank.balance),-5000000);
  assert.equal(Number(marked.value.value)-Number(marked.asset.balance),-2000000);
  await post('/api/accounts',{name:'Broker cash detail',kind:'wallet',broker_for:asset.id});
  const broker=(await overview()).accounts.find(a=>a.name==='Broker cash detail');
  await post('/api/transactions',{date:today,from:'bank',to:broker.id,kind:'transfer',amount:'200000',ref:'broker-transfer'});
  await post('/api/transactions',{date:today,amount:'100000',kind:'dividend',to:broker.id,asset_account:asset.id,taxes:'5000',ref:'net-dividend'});
  await post('/api/transactions',{date:today,amount:'600000',kind:'investment_sell',from:asset.id,to:broker.id,
   cost_basis:'1000000',units:'10',fees:'10000',ref:'partial-sale'});
  await post('/api/valuations',{account:asset.id,date:today,value:'2400000',units:'40',verified:true});
  const partial=await read();
  assert.equal(Number(partial.asset.balance),4000000);
  assert.equal(Number(partial.result.realized),-400000);
  assert.equal(Number(partial.result.investment_income),100000);
  assert.equal(Number(partial.result.fees_and_taxes),20000);
  assert.equal(Number(partial.result.units),40);
  assert.equal(partial.history.length,1);
  assert.equal(Number((await overview()).accounts.find(a=>a.id===broker.id).balance),900000);
  assert.equal((await request('/api/transactions',{...investment,amount:'10000',ref:'historical-basis-correction',
    target:buy.id,revision:1})).statusCode,400);
 }finally{await app.close()}
});

test('optimized spending benchmark exactly matches the calendar allowance on every day',async()=>{
 const {openDatabase}=await import('../server/db.ts');
 const db=await openDatabase('memory://');
 try{
  await db.query(`insert into plans(id,name,kind,starts,ends,budget,pause_daily) values
   ('pause-a','Trip A','event','2026-12-23','2026-12-26',90000,true),
   ('pause-b','Trip B','event','2026-12-25','2026-12-27',90000,true)`);
  const {rows}=await db.query(`select count(*)::int mismatches from routine_pace('2026-12-01') chart
    where chart.accrued<>(select coalesce(sum(r.accrued),0) from routine_calendar('2026-12-01',chart.day) r where r.mode='daily')`);
  assert.equal((rows[0] as any).mismatches,0);
 }finally{await db.close()}
});
