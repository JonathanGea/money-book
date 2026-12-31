import {test} from 'node:test';
import assert from 'node:assert/strict';
import {makeApp} from '../server/app.ts';
import {readFile} from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';
import {migrate} from '../server/migrations.ts';

const today='2026-12-30';
const earlier='2026-12-29';

test('managed portfolio uses dated marks, exact basis, proportional purpose and confirmed settlement',async()=>{
 const old=process.env.MONEYBOOK_FIXTURE_CLOCK;
 process.env.MONEYBOOK_FIXTURE_CLOCK='1';
 const app=await makeApp('memory://');
 if(old===undefined) delete process.env.MONEYBOOK_FIXTURE_CLOCK; else process.env.MONEYBOOK_FIXTURE_CLOCK=old;
 try {
  let seq=0;
  const post=async(url:string,payload:any,status=200)=>{
   const response=await app.inject({method:'POST',url,payload});
   assert.equal(response.statusCode,status,response.body);
   return response.json();
  };
  const action=(action:string,body:any,status=200)=>post('/api/wealth',{ref:'sol-'+(++seq),action,...body},status);
  const report=async(query='')=>{
   const response=await app.inject('/api/wealth'+query);
   assert.equal(response.statusCode,200,response.body);
   return response.json();
  };
  const account='sol-share';
  const position=async()=>((await report()).holdings.find(h=>h.account===account));
  const mark=(value:string,meta={})=>post('/api/valuations',{account,date:today,value,verified:true,...meta});
  const bank=async()=>Number((await app.inject('/api/overview')).json().accounts.find(a=>a.id==='bank').balance);
  await post('/api/accounts',{id:account,name:'Synthetic share',kind:'investment'});
  await action('instrument',{account,instrument:'share',quantity_mode:'fraction',liquidity:'sale',settlement_days:2});
  await action('goal',{goal:'house',name:'House',target:'30000000'});
  const cashBefore=await bank();
  await action('buy',{account,cash:'bank',date:earlier,quantity:'1',amount:'10000000',fees:'10000',taxes:'0'});
  assert.equal((await position()).currentValue,null);
  assert.equal((await position()).quantity,'1');
  assert.equal(await bank(),cashBefore-10000000);
  await post('/api/valuations',{account,date:'2027-01-02',value:'9000000',verified:true});
  assert.equal((await position()).valuationStatus,'future_only');
  await post('/api/settings',{name:'Valuation Max Age (days)',effective:earlier,value:'0'});
  await post('/api/valuations',{account,date:earlier,value:'8500000',verified:true});
  assert.equal((await position()).valuationStatus,'stale');
  await action('allocation',{account,goal:'house',date:earlier,quantity:'0.6',direction:'reserve'});
  await action('allocation',{account,goal:'house',date:earlier,quantity:'0.400000000001',direction:'reserve'},400);
  await mark('8000000',{exit_cost:'50000'});
  let h=await position();
  assert.equal(Number(h.unrealized),-2e6);
  assert.equal(Number(h.unrealizedPct),-20);
  const slices=(await report()).allocations.filter(a=>a.account===account);
  assert.equal(Number(slices.find(a=>a.goal===null).currentValue),3.2e6);
  assert.equal(Number(slices.find(a=>a.goal==='house').currentValue),4.8e6);
  await mark('12000000',{net_quote:'11950000'});
  assert.equal(Number((await position()).unrealizedPct),20);
  await post('/api/valuations',{account,date:today,value:'12000000',units:'1',verified:true},400);
  const sold=await action('sell',{account,cash:'bank',date:today,quantity:'0.4',amount:'5000000',fees:'10000',taxes:'2000',expected_on:'2027-01-02'});
  h=await position();
  assert.equal(h.valuationStatus,'post_trade');
  assert.equal(Number(h.remainingBasis),6e6);
  assert.equal(Number(h.realized),1e6);
  assert.equal(Number(h.unsettledProceeds),5e6);
  assert.equal(await bank(),cashBefore-10e6);
  assert.equal(Number((await report()).allocations.find(a=>a.account===account&&a.goal==='house'&&a.liquidity==='settlement').estimatedNet),3e6);
  await mark('7200000',{exit_cost:'50000'});
  assert.equal(Number((await position()).unrealized),1.2e6);
  await post('/api/transactions',{kind:'dividend',date:today,amount:'100000',to:'bank',asset_account:account,taxes:'20000',ref:'sol-dividend'});
  assert.equal(Number((await position()).netDividend),100000);
  const settlement={action:'settle',ref:'sol-exactly-once',trade:sold.journal,date:today};
  const first=await post('/api/wealth',settlement);
  assert.deepEqual(await post('/api/wealth',settlement),first);
  await action('settle',{trade:sold.journal,date:today},400);
  assert.equal(await bank(),cashBefore-4.9e6);
  assert.equal(Number((await position()).settledProceeds),5e6);
  assert.equal(Number((await report()).allocations.find(a=>a.account==='bank'&&a.goal==='house').estimatedNet),3e6);
  await post('/api/transactions',{ref:'sol-protected-withdrawal',kind:'expense',amount:String(await bank()-2999999),date:today,from:'bank',category:'bills'},400);
  await action('goal_cash',{goal:'house',kind:'expense',cash:'bank',amount:'100000',date:today,category:'bills'});
  assert.equal(Number((await report()).allocations.find(a=>a.account==='bank'&&a.goal==='house').estimatedNet),2.9e6);
  const unknown=await action('sell',{account,cash:'bank',date:today,quantity:'0.1',amount:'1200000'});
  assert.equal((await position()).tradeCostsIncomplete,true);
  const beforeScheduling=(await report()).settlements.find(t=>t.trade===unknown.journal);
  assert.equal(beforeScheduling.expectedOn,'2027-01-01');
  await action('settlement_schedule',{trade:unknown.journal,expected_on:null});
  assert.equal((await report()).settlements.find(t=>t.trade===unknown.journal).status,'date_unknown');
  await post('/api/wealth',{...settlement,trade:unknown.journal},409);
  assert.equal((await app.inject('/api/overview')).json().wealth.asOf,today);
 } finally {await app.close();}
});

test('migration preserves existing ledger and computes goal, cash, deposit and Circle scenarios',async()=>{
 const db=new PGlite();
 try {
  await migrate(db);
  await migrate(db);
  let seq=0;
  const query=async(sql:string,args:any[]=[])=>((await db.query(sql,args)).rows as any[]);
  const command=async(action:string,body:any,pAsOf=today)=>(await query(
   'select wealth_command($1,$2,$3) result',[JSON.stringify({action,...body}),'case-'+(++seq),pAsOf]))[0].result;
  const tx=async(body:any,source='web')=>(await query('select record_transaction($1,$2,$3) id',[JSON.stringify(body),source,'case-'+(++seq)]))[0].id;
  const report=async(asOf=today,horizon='2027-01-15')=>(await query('select wealth_report($1,$2,null) report',[asOf,horizon]))[0].report;
  await query(`insert into accounts(id,name,kind,due_day) values
   ('operate','Operating','bank',null),('reserve','Emergency','bank',null),('card-test','Card','credit',10),
   ('market','Market','investment',null),('locked','House deposit','investment',null),('round','Circle','arisan',null)`);
  for(const [to,amount] of [['operate','35000000'],['reserve','10000000'],['round','10000000']]) {
   await tx({kind:'opening',date:earlier,to,amount},'opening');
  }
  await tx({kind:'opening',side:'credit',from:'card-test',date:earlier,amount:'2000000'},'opening');
  await command('instrument',{account:'market',instrument:'share',quantity_mode:'units',liquidity:'sale',settlement_days:2});
  await command('instrument',{account:'locked',instrument:'deposit',quantity_mode:'fraction',liquidity:'locked',available_on:'2027-06-29'});
  await command('buy',{account:'market',cash:'operate',date:earlier,quantity:'100',amount:'8000000',fees:'0',taxes:'0'});
  await command('buy',{account:'locked',cash:'operate',date:earlier,quantity:'1',amount:'15000000',fees:'0',taxes:'0'});
  await command('deposit',{account:'locked',bank:'Synthetic bank',principal:'15000000',opened:earlier,maturity:'2027-06-29',
   annual_rate:'0.04',interest_tax:'0.2',term_year_fraction:'0.5',payout:'maturity',rollover:false,early:'prohibited'});
  await command('goal',{goal:'rain',name:'Emergency',target:'20000000',emergency:true});
  await command('goal',{goal:'house',name:'House',target:'30000000'});
  await command('allocation',{account:'reserve',goal:'rain',date:today,quantity:'10000000',direction:'reserve'});
  await command('allocation',{account:'locked',goal:'house',date:today,quantity:'1',direction:'reserve'});
  await query(`insert into valuations(account,on_date,value,units,verified,exit_cost,available_on) values ('market',$1,8000000,100,true,50000,'2027-01-02')`,[today]);
  await query(`insert into arisan_slots(id,account,name,payout_due,payout_right,opening_paid) values
    ('slot','round','Synthetic circle','2027-03-01',10000000,10000000)`);
  await command('circle_terms',{slot:'slot',date:earlier,incurred_total:'10000000'});
  const initial=await report();
  assert.equal(Number(initial.cash.liquid),22e6);
  assert.equal(Number(initial.protectedFunds.currentValue),25e6);
  assert.equal(Number(initial.protectedFunds.readyNow),10e6);
  assert.equal(Number(initial.cash.requiredReserve),2e6);
  assert.equal(Number(initial.cash.spendable),10e6);
  assert.equal(Number(initial.netWorth.nominal),53e6);
  assert.equal(Number(initial.netWorth.conservative),43e6);
  assert.equal(initial.emergency.runwayMonths,null);
  await query(`insert into owner_setting_versions values ('Essential Monthly Expenses (Rp)',$1,'4000000'),('Emergency Reserve Months',$1,'3')`,[today]);
  assert.equal(Number((await report()).emergency.runwayMonths),2.5);
  await command('goal_cash',{goal:'rain',kind:'transfer',cash:'reserve',account:'operate',date:today,amount:'2000000'});
  assert.equal(Number((await report()).cash.spendable),10e6);
  await command('circle_terms',{slot:'slot',date:earlier,incurred_total:'12000000',recovery_quote:'4000000'});
  await command('circle_payout',{slot:'slot',cash:'operate',date:today,amount:'3000000'});
  await command('circle_write_off',{slot:'slot',date:today,amount:'1000000'});
  const circle=(await report()).circles[0];
  assert.equal(Number(circle.received),3e6);
  assert.equal(Number(circle.claim),6e6);
  assert.equal(Number(circle.obligation),2e6);
  assert.equal(Number(circle.writtenOff),1e6);
  assert.equal(Number(circle.recovery),4e6);
  assert.equal((await query("select sum(earnings) income,sum(spending) spent from activity where source='wealth-circle'"))[0].income,'0');
  await command('deposit',{account:'locked',bank:'Synthetic bank',principal:'10000000',opened:earlier,maturity:'2027-06-29',
   annual_rate:'0.04',interest_tax:'0.2',term_year_fraction:'0.5',payout:'maturity',rollover:false,early:'allowed',
   penalty_rate:'0.005',forfeit_interest:true});
  const deposit=(await report()).deposits[0];
  assert.equal(Number(deposit.projectedPayout),10160000);
  assert.equal(Number(deposit.earlyRedemption),9950000);

  // A separate house scenario uses its own assets and no duplicate plan.
  await query(`insert into accounts(id,name,kind) values
   ('house-bank','House bank','bank'),('house-stock','Stock','investment'),('house-gold','Gold','investment')`);
  await tx({kind:'opening',date:earlier,to:'house-bank',amount:'30000000'},'opening');
  await command('goal',{goal:'house-case',name:'House scenario',target:'30000000',due:'2027-01-15'});
  for(const [id,instrument,value] of [['house-stock','share','8000000'],['house-gold','gold','9000000']]) {
   await command('instrument',{account:id,instrument,quantity_mode:'units',liquidity:'sale',settlement_days:2});
   await command('buy',{account:id,cash:'house-bank',date:earlier,quantity:'10',amount:'10000000',fees:'0',taxes:'0'});
   await command('allocation',{account:id,goal:'house-case',date:today,quantity:'10',direction:'reserve'});
   await query('insert into valuations(account,on_date,value,units,verified,exit_cost) values($1,$2,$3,10,true,50000)',[id,today,value]);
  }
  await command('allocation',{account:'house-bank',goal:'house-case',date:today,quantity:'10000000',direction:'reserve'});
  const house=(await report()).goals.find(g=>g.id==='house-case');
  assert.equal(Number(house.cost),30e6);
  assert.equal(Number(house.currentValue),27e6);
  assert.equal(Number(house.estimatedNet),26.9e6);
  assert.equal(Number(house.progressPct).toFixed(1),'89.7');
  assert.equal(Number(house.readyNow),10e6);
  assert.equal(Number(house.needsSaleOrSettlement),16.9e6);
  assert.equal(Number(house.shortfall),3.1e6);
  await query("update valuations set exit_cost=null where account='house-gold'");
  const incomplete=(await report()).goals.find(g=>g.id==='house-case');
  assert.equal(incomplete.provisional,true);
  assert.equal(incomplete.unknownNet,1);
  assert.equal(Number(incomplete.estimatedNet),17.95e6);
  const forecasted=await query("select amount from auto_forecast($1,'2027-06-30') where ref='wealth-deposit:locked'",[today]);
  assert.equal(Number(forecasted[0].amount),10160000);
  const redeemed=await command('sell',{account:'locked',cash:'operate',date:today,quantity:'1',amount:'9950000',fees:'50000',taxes:'0'});
  assert.equal(Number((await report()).deposits[0].projectedPayout),0);
  await command('settle',{trade:redeemed.journal,date:today});
  assert.equal(Number((await report()).holdings.find(h=>h.account==='locked').settledProceeds),9950000);
  await query(`insert into accounts(id,name,kind) values ('maturing','Maturing deposit','investment')`);
  await command('instrument',{account:'maturing',instrument:'deposit',quantity_mode:'fraction',liquidity:'locked',available_on:'2027-06-29'});
  await command('buy',{account:'maturing',cash:'operate',date:today,quantity:'1',amount:'10000000',fees:'0',taxes:'0'});
  const terms={account:'maturing',bank:'Synthetic bank',principal:'10000000',opened:today,maturity:'2027-06-29',
   annual_rate:'0.04',interest_tax:'0.2',term_year_fraction:'0.5',payout:'maturity',rollover:false,early:'prohibited'};
  await command('deposit',terms);
  await assert.rejects(command('sell',{account:'maturing',cash:'operate',date:today,quantity:'1',amount:'9950000'}),{code:'22023'});
  await command('deposit',{...terms,early:'unknown',rollover:true});
  assert.equal((await report()).deposits.find(d=>d.account==='maturing').projectedPayout,null);
  assert.equal((await report()).deposits.find(d=>d.account==='maturing').earlyRedemption,null);
  await command('deposit',{...terms,payout:'capitalized',capitalization_periods:1});
  await command('deposit_interest',{account:'maturing',date:'2027-03-27',amount:'60000',payout:'capitalize'},'2027-03-27');
  const mid=(await report('2027-03-27','2027-06-30')).deposits.find(d=>d.account==='maturing');
  assert.equal(Number(mid.principal),10060000);
  assert.equal(Number(mid.projectedPayout),10160000);
  const matureTrade=await command('sell',{account:'maturing',cash:'operate',date:'2027-06-29',quantity:'1',amount:'10060000'},'2027-06-29');
  await command('settle',{trade:matureTrade.journal,date:'2027-06-29',interest_amount:'100000'},'2027-06-29');
  const maturity=(await report('2027-06-29','2027-06-30')).holdings.find(h=>h.account==='maturing');
  assert.equal(Number(maturity.settledProceeds),10060000);
  assert.equal(Number(maturity.netInterest),160000);
  assert.equal(Number(maturity.realized),0);
  await db.exec(await readFile(new URL('../db/bootstrap/roles.sql',import.meta.url),'utf8'));
  await db.exec('set role moneybook_app');
  assert.equal((await report()).asOf,today);
  assert.equal((await command('goal',{goal:'role-goal',name:'Role check',target:'100'})).ok,true);
  await assert.rejects(query("select * from wealth_requests"),{code:'42501'});
  await db.exec('reset role');
  await db.exec('set role moneybook_dot');
  await assert.rejects(query("select wealth_report($1,null,null)",[today]),{code:'42501'});
 } finally {await db.close();}
});
