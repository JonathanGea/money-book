import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readdir,readFile} from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';
import {migrate} from '../server/migrations.ts';
import {makeApp} from '../server/app.ts';

test('optional forecasts are dated, separate, read-only and excluded when posted',async()=>{
 process.env.MONEYBOOK_FIXTURE_CLOCK='1';
 const app=await makeApp('memory://');
 try{
  async function request(path:string,payload?:any,status=200){
   const response=await app.inject({method:payload?'POST':'GET',url:'/api/'+path,payload});
   assert.equal(response.statusCode,status,response.body);
   return response.json();
  }
  for(const [goal,target] of [['priority','3000000'],['second','2000000']]){
   await request('wealth',{action:'goal',ref:goal,goal,name:goal,target,due:'2027-01-31',emergency:goal==='priority'});
  }
  await request('forecast',{date:'2027-01-25',title:'Salary',amount:'5000000',reserve_key:'salary',optional:false});
  await request('forecast',{date:'2027-01-26',title:'Required bill',amount:'-1500000',reserve_key:'bill:synthetic',optional:false});
  await request('forecast',{date:'2027-01-27',title:'THR',amount:'2000000',reserve_key:'bonus:synthetic',optional:true});
  const baseline=await request('goals/plan?through=2027-02-05');
  const ref=baseline.optionalIncome.find(x=>x.title==='THR').ref;
  const original=await request('transactions');
  const wealth=await request('wealth');
  const compare=(optionalIncome?:any[],status=200)=>request('goals/plan/compare',{through:'2027-02-05',optionalIncome},status);
  const onTime=await compare([{ref}]);
  assert.equal(onTime.base.estimate,'base');
  assert.equal(onTime.scenario.estimate,'optional');
  assert.equal(onTime.base.cycles[0].surplus,'3500000');
  assert.equal(onTime.base.cycles[0].gap,'1500000');
  assert.deepEqual(onTime.base.cycles[0].goals.map(g=>[g.goal,g.funded]),[['priority','3000000'],['second','500000']]);
  assert.equal(onTime.scenario.cycles[0].optionalIncome,'2000000');
  assert.equal(onTime.scenario.cycles[0].gap,'0');
  assert.equal((await compare([{ref,date:'2027-02-02'}])).scenario.cycles[0].gap,'1500000');
  assert.equal((await compare([{ref,amount:'500000'}])).scenario.cycles[0].gap,'1000000');
  assert.equal((await compare([{ref,amount:'0'}])).scenario.cycles[0].gap,'1500000');
  assert.equal((await compare()).scenario.cycles[0].gap,'1500000');
  await compare([{ref},{ref}],400);
  await compare([{ref:'unknown'}],400);
  await compare([{ref,amount:500000}],400);
  assert.deepEqual(await request('wealth'),wealth);
  assert.deepEqual(await request('transactions'),original);

  const journal=await request('transactions',{ref:'actual-bonus',kind:'income',to:'bank',amount:'2000000',date:'2026-12-30'});
  await request('forecast',{id:ref.split(':')[1],date:'2027-01-27',title:'THR',amount:'2000000',
   optional:true,reserve_key:'bonus:synthetic',settled_by:journal.id});
  const after=await compare([{ref,amount:'9000000'}]);
  assert.equal(after.scenario.selectedOptionalIncome[0].status,'posted');
  assert.equal(after.scenario.selectedOptionalIncome[0].includedAmount,'0');
  assert.equal(after.scenario.cycles[0].optionalIncome,'0');
  assert.equal(after.scenario.cycles[0].gap,after.base.cycles[0].gap);
  assert.equal(Number(after.base.openingOperatingCash)-Number(onTime.base.openingOperatingCash),2000000);

  const noSalary=await request('goals/plan/compare',{through:'2027-01-24'});
  assert.equal(noSalary.base.cycles.length,0);
  assert.ok(noSalary.base.provisional);
  for(const month of ['04','05']){
   await request('forecast',{date:`2027-${month}-18`,title:`Circle installment ${month}`,
    amount:'500000',arisan_slot:'demo-slot-1',optional:true});
  }
  const circlePlan=await request('goals/plan?through=2027-06-01');
  assert.ok(!circlePlan.optionalIncome.some(x=>x.ref==='arisan-payout:demo-slot-1'));
  const circleOptions=circlePlan.optionalIncome.filter(x=>x.sourceKey==='circle:demo-slot-1');
  assert.equal(circleOptions.length,2);
  await request('goals/plan/compare',{through:'2027-06-01',optionalIncome:circleOptions.map(x=>({ref:x.ref}))},400);
  const floor=Number(after.base.openingOperatingCash)+4000000;
  await request('settings',{name:'Minimum Cash Floor (Rp)',effective:'2026-12-30',value:String(floor)});
  assert.equal((await compare([{ref}])).scenario.cycles[0].surplus,'0');

  for(const id of ['from-bank','to-bank'])await request('accounts',{id,name:id,kind:'bank'});
  await request('openings',{account:'from-bank',amount:'6000000',date:'2026-12-01'});
  await request('wealth',{action:'allocation',ref:'alloc-api',account:'from-bank',goal:'priority',
   date:'2026-12-02',quantity:'3000000',direction:'reserve'});
  const moved=await request('wealth',{action:'goal_cash',ref:'transfer-api',kind:'transfer',goal:'priority',
   cash:'from-bank',account:'to-bank',date:'2026-12-03',amount:'3000000'});
  const correction={ref:'verified-cancel-api',journal:moved.journal,revision:1,date:'2026-12-30',
   verified:true,evidence:'Synthetic statement 10',reason:'Transfer canceled'};
  const result=await request('reconciliation/managed-reversals',correction);
  assert.deepEqual(await request('reconciliation/managed-reversals',correction),result);
  assert.equal(result.originalJournal,moved.journal);
  assert.equal((await request('reconciliation/from-bank')).corrections[0].journal,result.journal);
 }finally{
  await app.close();
  delete process.env.MONEYBOOK_FIXTURE_CLOCK;
 }
});

test('upgrade preserves managed history and reversal compensates cash and allocation atomically',async()=>{
 const db=new PGlite();
 const folder=new URL('../db/migrations/',import.meta.url);
 const q=async(sql:string,args:any[]=[])=>((await db.query(sql,args)).rows as any[]);
 try{
  await db.exec('create table schema_migrations(version text primary key)');
  for(const file of (await readdir(folder)).filter(f=>/^0[0-2][0-9]\.sql$/.test(f)&&f<'027.sql').sort()){
   await db.exec(await readFile(new URL(file,folder),'utf8'));
   await q('insert into schema_migrations values($1)',[file]);
  }
  const tx=async(body:any,ref:string,actor='web')=>(await q('select record_transaction($1,$2,$3)::text id',[JSON.stringify(body),actor,ref]))[0].id;
  const wealth=async(body:any,ref:string)=>(await q("select wealth_command($1,$2,date '2026-12-30') result",[JSON.stringify(body),ref]))[0].result;
  const report=async(day='2026-12-30')=>(await q('select wealth_report($1,null,null) report',[day]))[0].report;
  const reverse=async(body:any)=>(await q("select reverse_goal_cash_transfer($1,date '2026-12-30') result",[JSON.stringify(body)]))[0].result;
  await q("insert into accounts(id,name,kind) values ('left','Left','bank'),('right','Right','bank'),('later','Later','wallet'),('dependent','Dependent','bank'),('holding','Holding','investment')");
  await tx({kind:'opening',date:'2026-12-01',to:'left',amount:'12000000'},'open','opening');
  await tx({kind:'opening',date:'2026-12-01',to:'dependent',amount:'4000000'},'open2','opening');
  await wealth({action:'goal',goal:'home',name:'Home',target:'10000000',due:'2027-06-01'},'goal');
  await wealth({action:'allocation',account:'left',goal:'home',date:'2026-12-10',quantity:'6000000',direction:'reserve'},'earmark');
  await wealth({action:'allocation',account:'dependent',goal:'home',date:'2026-12-10',quantity:'4000000',direction:'reserve'},'earmark2');
  const movement=await wealth({action:'goal_cash',kind:'transfer',cash:'left',account:'right',goal:'home',date:'2026-12-15',amount:'3000000'},'movement');
  const dependent=await wealth({action:'goal_cash',kind:'transfer',cash:'dependent',account:'later',goal:'home',date:'2026-12-16',amount:'2000000'},'dependent');
  await wealth({action:'instrument',account:'holding',instrument:'share',quantity_mode:'units',liquidity:'sale'},'inst');
  const buy=await wealth({action:'buy',account:'holding',cash:'later',goal:'home',date:'2026-12-17',amount:'1000000',quantity:'10'},'buy');
  const before=await report();
  const originalPostings=await q('select * from postings order by id,account,delta');
  await migrate(db);
  await migrate(db);
  assert.deepEqual(await report(),before);
  assert.deepEqual(await q('select * from postings order by id,account,delta'),originalPostings);
  const correction={ref:'cancel-1',journal:movement.journal,revision:1,date:'2026-12-30',
   verified:true,evidence:'Bank cancellation line 3',reason:'Verified transfer canceled'};
  await assert.rejects(reverse({...correction,verified:false}),/Verified evidence/);
  await assert.rejects(reverse({...correction,journal:dependent.journal}),/later cash activity/);
  await assert.rejects(reverse({...correction,journal:buy.journal}),/Only documented/);
  assert.deepEqual(await report(),before);
  assert.deepEqual(await q('select * from postings order by id,account,delta'),originalPostings);

  const outlook=await q("select * from forecast_balance('2026-12-30','2027-02-01',true)");
  const budget=await q("select * from routine_calendar('2026-12-01','2026-12-30')");
  const reversed=await reverse(correction);
  assert.deepEqual(await reverse(correction),reversed);
  await assert.rejects(reverse({...correction,ref:'duplicate'}),/already reversed/);
  await assert.rejects(reverse({...correction,reason:'Edited'}),/different payload/);
  await assert.rejects(reverse({...correction,ref:'reverse-reversal',journal:reversed.journal}),/already reversed/);
  const after=await report();
  assert.deepEqual(after.netWorth,before.netWorth);
  assert.deepEqual(await q("select * from forecast_balance('2026-12-30','2027-02-01',true)"),outlook);
  assert.deepEqual(await q("select * from routine_calendar('2026-12-01','2026-12-30')"),budget);
  assert.deepEqual(after.portfolio,before.portfolio);
  assert.equal(after.cashAccounts.find(x=>x.account==='left').balance,'12000000');
  assert.equal(Number(after.cashAccounts.find(x=>x.account==='right').balance),0);
  assert.equal(Number((await report('2026-12-29')).cashAccounts.find(x=>x.account==='right').balance),3000000);
  assert.equal(after.goals[0].readyNow,before.goals[0].readyNow);
  const audit=(await q("select reconciliation_report('left','2026-12-30') report"))[0].report;
  assert.equal(audit.corrections[0].originalJournal,movement.journal);
  const activity=await q("select spending,earnings from activity where id in ($1,$2)",[movement.journal,reversed.journal]);
  assert.deepEqual(activity,[{spending:'0',earnings:'0'},{spending:'0',earnings:'0'}]);
  assert.equal((await q("select count(*)::int n from reconciliation_corrections"))[0].n,1);
 }finally{await db.close()}
});
