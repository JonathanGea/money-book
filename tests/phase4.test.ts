import {test} from 'node:test';
import assert from 'node:assert/strict';
import {PGlite} from '@electric-sql/pglite';
import {migrate} from '../server/migrations.ts';
import {makeApp} from '../server/app.ts';

const today='2026-12-30';

test('reconciliation API keeps evidence, reports exact variance, and audits verified corrections',async()=>{
 const old=process.env.MONEYBOOK_FIXTURE_CLOCK;
 process.env.MONEYBOOK_FIXTURE_CLOCK='1';
 const app=await makeApp('memory://');
 if(old===undefined)delete process.env.MONEYBOOK_FIXTURE_CLOCK;else process.env.MONEYBOOK_FIXTURE_CLOCK=old;
 try{
  async function post(url:string,payload:any,status=200){
   const response=await app.inject({method:'POST',url,payload});
   assert.equal(response.statusCode,status,response.body);
   const result=response.json();if(status===200)assert.ok(!result.error,response.body);
   return result;
  }
  const report=async()=>(await app.inject('/api/reconciliation/recon-bank')).json();
  await post('/api/accounts',{id:'recon-bank',name:'Synthetic bank',kind:'bank'});
  await post('/api/openings',{account:'recon-bank',date:'2026-12-01',amount:'12000000'});
  const observation={ref:'statement-bank-15',account:'recon-bank',observedAt:'2026-12-15T23:59:59+07:00',
   currency:'IDR',measure:'posted',observed:'11950000',source:'statement_import',verified:true};
  await post('/api/reconciliation',observation);
  await post('/api/reconciliation',observation);
  await post('/api/reconciliation',{...observation,observed:'12000000'},409);
  assert.equal((await report()).observations.length,1);
  assert.equal((await report()).observations[0].variance,'-50000');
  assert.equal((await report()).observations[0].status,'review');
  await post('/api/reconciliation',{...observation,ref:'midday',observedAt:'2026-12-16T12:00:00+07:00'});
  assert.equal((await report()).observations[0].variance,null);
  const correction={ref:'bank-expense-15',action:'record',reason:'Missing cardless debit',evidence:'Statement line 17',
   verified:true,transaction:{kind:'expense',date:'2026-12-15',amount:'50000',from:'recon-bank',category:'bills'}};
  await post('/api/reconciliation/corrections',{...correction,verified:false},400);
  const posted=await post('/api/reconciliation/corrections',correction);
  assert.deepEqual(await post('/api/reconciliation/corrections',correction),posted);
  const after=await report();
  assert.equal(after.observations[1].variance,'0');
  assert.equal(after.observations[1].varianceAtCapture,'-50000');
  assert.equal(after.observations[1].status,'reconciled');
  assert.ok(after.lastReconciled);
  await post('/api/reconciliation/corrections',{ref:'reverse-15',action:'reverse',journal:posted.journal,revision:1,date:today,
   verified:true,evidence:'Bank reversal confirmation',reason:'Debit canceled'});
  assert.equal((await report()).observations[1].variance,'0','a later reversal cannot change the prior comparison');
  await post('/api/accounts',{id:'recon-card',name:'Synthetic card',kind:'credit',due_day:15});
  await post('/api/openings',{account:'recon-card',date:'2026-12-01',amount:'-2000000'});
  await post('/api/reconciliation',{...observation,ref:'card-statement',account:'recon-card',measure:'statement',observed:'1300000'});
  await post('/api/reconciliation',{...observation,ref:'card-outstanding',account:'recon-card',measure:'outstanding',observed:'2000000'});
  const card=(await app.inject('/api/reconciliation/recon-card')).json();
  assert.deepEqual(card.observations.map(o=>[o.measure,o.variance]),[['outstanding','0'],['statement',null]]);
  assert.deepEqual(new Set((await report()).corrections.map(c=>c.action)),new Set(['record','reverse']));
  await post('/api/settings',{name:'Reconciliation Max Age (days)',effective:today,value:'4'});
  assert.equal((await report()).observations[1].status,'stale');
  const before=(await app.inject('/api/overview?month=2026-12')).json();
  const subtotal=(data:any,category:string)=>Number(data.subcategoryShare.find(x=>x.category===category)?.spent??0);
  const budget=(data:any)=>Number(data.budgets.find(x=>x.category==='meals').spent);
  assert.deepEqual(before.categories.find(x=>x.id==='FDLY'),{
   id:'FDLY',parent:'food',name:'Food Delivery',archived:false,icon_key:'meal',
   budget_pool:'meals',budget_mode:'daily',budget_period:'monthly'
  });
  await post('/api/budgets',{category:'FDLY',effective:'2026-12-01',amount:'100000',mode:'daily'},400);
  await post('/api/transactions',{ref:'delivery-charge',date:today,kind:'expense',from:'recon-bank',amount:'75000',category:'FDLY'});
  await post('/api/transactions',{ref:'delivery-refund',date:today,kind:'refund',to:'recon-bank',amount:'25000',category:'FDLY'});
  await post('/api/transactions',{ref:'direct-meal',date:today,kind:'expense',from:'recon-bank',amount:'20000',category:'meals'});
  const afterDelivery=(await app.inject('/api/overview?month=2026-12')).json();
  assert.equal(subtotal(afterDelivery,'FDLY'),50000);
  assert.equal(subtotal(afterDelivery,'meals')-subtotal(before,'meals'),20000);
  assert.equal(budget(afterDelivery)-budget(before),70000);
  assert.equal(afterDelivery.budgets.some(x=>x.category==='FDLY'),false);
  assert.equal(Number(afterDelivery.summary.spending)-Number(before.summary.spending),70000);
  const waterfall=await app.inject('/api/insights/wealth-change?start=2026-12-01&end=2026-12-30&basis=nominal');
  assert.equal(waterfall.statusCode,200);
  assert.equal(Number(waterfall.json().components.externalCapital),0);
  assert.notEqual(Number(waterfall.json().components.openingAdjustments),0);
  assert.equal((await app.inject('/api/goals/plan?through=2027-02-01')).statusCode,200);
 }finally{await app.close()}
});

test('attribution, salary competition, historical pricing and effective evidence use exact synthetic amounts',async()=>{
 const db=new PGlite();
 try{
  const query=async(sql:string,args:any[]=[])=>((await db.query(sql,args)).rows as any[]);
  let seq=0;
  await migrate(db);
  await migrate(db);
  const command=async(action:string,body:any,now=today)=>(await query(
   'select wealth_command($1,$2,$3) result',[JSON.stringify({action,...body}),'p4-'+(++seq),now]))[0].result;
  const tx=async(body:any,source='web')=>(await query('select record_transaction($1,$2,$3) id',
   [JSON.stringify(body),source,'p4-'+(++seq)]))[0].id;
  await query("insert into accounts(id,name,kind) values ('cash','Cash','bank'),('other','Other','bank'),('equity-h','Holding','investment'),('term-h','Term','investment')");
  await query("insert into categories(id,name) values ('salary','Salary'),('living','Living')");
  await tx({kind:'opening',to:'cash',date:'2026-11-01',amount:'40000000'},'opening');
  await command('instrument',{account:'equity-h',instrument:'share',quantity_mode:'units',liquidity:'sale'});
  await command('buy',{account:'equity-h',cash:'cash',date:'2026-11-30',quantity:'100',amount:'10000000'});
  await query("insert into valuations(account,on_date,value,units,verified,unit_price) values ('equity-h','2026-11-30',10000000,100,true,100000)");
  await tx({kind:'income',to:'cash',date:'2026-12-15',amount:'9700000',category:'salary'});
  await tx({kind:'expense',from:'cash',date:'2026-12-20',amount:'7100000',category:'living'});
  await tx({kind:'refund',to:'cash',date:'2026-12-21',amount:'100000',category:'living'});
  await tx({kind:'transfer',from:'cash',to:'other',date:'2026-12-25',amount:'2000000'});
  await tx({kind:'dividend',to:'cash',date:'2026-12-26',amount:'300000',asset_account:'equity-h',taxes:'10000'});
  await query("insert into valuations(account,on_date,value,units,verified,unit_price) values ('equity-h',$1,8000000,100,true,80000)",[today]);
  const change=(await query("select wealth_change('2026-12-01',$1,'nominal') result",[today]))[0].result;
  assert.equal(Number(change.opening),40e6);
  assert.equal(Number(change.closing),41e6);
  assert.equal(Number(change.components.unrealizedChange),-2e6);
  assert.equal(Number(change.components.netPortfolioIncome),.3e6);
  assert.equal(Number(change.residual),0);
  await command('sell',{account:'equity-h',cash:'cash',date:'2026-12-31',quantity:'40',amount:'5000000',
   exit_breakdown:{commission:'50000'}},'2026-12-31');
  await query("insert into valuations(account,on_date,value,units,verified,unit_price) values ('equity-h','2026-12-31',7200000,60,true,120000)");
  const marked=(await query("select wealth_report('2026-12-31',null,null) result"))[0].result;
  assert.equal(Number(marked.holdings.find(h=>h.account==='equity-h').realizedPct),25);
  assert.equal(Number(marked.holdings.find(h=>h.account==='equity-h').unitPrice),120000);
  assert.equal(marked.settlements[0].exitBreakdown.commission,'50000');
  const sale=(await query("select wealth_change('2026-12-31','2026-12-31','nominal') result"))[0].result;
  assert.equal(Number(sale.components.realizedPnL),1e6);
  assert.equal(Number(sale.residual),0);
  await command('sell',{account:'equity-h',cash:'cash',date:'2027-01-01',quantity:'10',amount:'1200000'},'2027-01-01');
  await query("insert into valuations(account,on_date,value,units,verified) values ('equity-h','2027-01-01',6000000,50,true)");
  const markup=(await query("select wealth_change('2027-01-01','2027-01-01','nominal') result"))[0].result;
  assert.equal(Number(markup.components.realizedPnL),200000);
  assert.equal(Number(markup.components.unrealizedChange),-200000);
  assert.equal(Number(markup.change),0);
  await command('instrument',{account:'term-h',instrument:'deposit',quantity_mode:'fraction',liquidity:'locked',available_on:'2027-06-30'});
  await command('buy',{account:'term-h',cash:'cash',date:today,quantity:'1',amount:'10000000'});
  const terms={account:'term-h',bank:'Synthetic',principal:'10000000',opened:today,maturity:'2027-06-30',
   annual_rate:'0.04',interest_tax:'0.2',term_year_fraction:'0.5',payout:'maturity',rollover:false,early:'prohibited'};
  await command('deposit',terms);
  await command('deposit',{...terms,annual_rate:'0.06',effective:'2027-01-01'},'2027-01-01');
  const version=async(day:string)=>(await query('select wealth_report($1,null,null) result',[day]))[0].result.deposits[0];
  assert.equal(Number((await version(today)).projectedPayout),10160000);
  assert.equal(Number((await version('2027-01-01')).projectedPayout),10240000);
  const evidence=(await query("select wealth_evidence_history('term-h') data"))[0].data;
  assert.equal(evidence.terms.length,2);
  assert.equal(evidence.terms[0].terms.principal,'10000000');
  await command('goal',{goal:'urgent',name:'Emergency',target:'3000000',due:'2027-01-31',emergency:true});
  await command('goal',{goal:'normal',name:'Regular',target:'2000000',due:'2027-01-31'});
  await query("insert into forecast_items(on_date,title,amount,reserve_key) values ('2027-01-25','Confirmed salary',5000000,'salary'),('2027-01-26','Required bill',-1500000,'bill:fixture')");
  const plan=(await query("select goal_plan_report($1,'2027-01-31') result",[today]))[0].result;
  assert.equal(Number(plan.cycles[0].surplus),3500000);
  assert.equal(Number(plan.cycles[0].gap),1500000);
  assert.deepEqual(plan.cycles[0].goals.map(g=>[g.goal,Number(g.funded)]),[['urgent',3000000],['normal',500000]]);
  const outcome=(await query("select goal_plan_report($1,'2027-01-31',$2::jsonb) result",
   [today,JSON.stringify([{goal:'normal',priority:1,target:'500000'},{goal:'urgent',priority:2}])]))[0].result;
  assert.equal(Number(outcome.cycles[0].gap),0);
  await query("insert into forecast_items(on_date,title,amount,optional) values ('2027-01-27','Uncertain bonus',8000000,true)");
  await query("insert into plans(id,name,kind,starts,ends,budget) values ('event-plan','Existing event','event','2027-01-28','2027-01-28',1000000)");
  await command('goal',{goal:'event-goal',name:'Event savings',target:'1000000',due:'2027-01-28',plan:'event-plan'});
  const linked=(await query("select goal_plan_report($1,'2027-01-31') result",[today]))[0].result;
  assert.equal(Number(linked.optionalIncome[0].amount),8000000);
  assert.equal(Number(linked.cycles[0].surplus),2500000);
  assert.equal(Number(linked.goals.find(g=>g.goal==='event-goal').planningGap),0);
  assert.equal(linked.cycles[0].goals.some(g=>g.goal==='event-goal'),false);
  const noSalary=(await query("select goal_plan_report($1,'2027-01-07') result",[today]))[0].result;
  assert.equal(noSalary.cycles.length,0);
  await query("insert into accounts(id,name,kind) values ('round-p4','Circle','arisan')");
  await tx({kind:'opening',to:'round-p4',date:'2026-12-01',amount:'10000000'},'opening');
  await query("insert into arisan_slots(id,account,name,opening_paid,payout_right) values ('slot-p4','round-p4','Slot',10000000,10000000)");
  await command('circle_terms',{slot:'slot-p4',date:today,incurred_total:'10000000'});
  await command('circle_terms',{slot:'slot-p4',date:today,incurred_total:'12000000',effective:'2027-01-02'},'2027-01-02');
  assert.equal((await query("select obligation::text from wealth_circle('2026-12-30')"))[0].obligation,'0');
  assert.equal((await query("select obligation::text from wealth_circle('2027-01-02')"))[0].obligation,'2000000');
  await command('circle_write_off',{slot:'slot-p4',date:'2027-01-03',amount:'1000000'},'2027-01-03');
  const loss=(await query("select wealth_change('2027-01-03','2027-01-03','conservative') result"))[0].result;
  assert.equal(Number(loss.components.writeOffs),-1000000);
  assert.equal(Number(loss.components.riskReclassification),1000000);
  assert.equal(Number(loss.change),0);
  await command('goal',{goal:'price',name:'Price',target:'500000000',due:'2031-12-30'});
  for(const [ref,rate] of [['price-a',null],['price-b','0'],['price-c','0.04']]){
   await query('select goal_plan_settings($1,$2)',[JSON.stringify({ref,goal:'price',mode:'today_price',basePrice:'500000000',
    baseDate:today,growthRate:rate}),today]);
   const priced=(await query("select goal_plan_report($1,'2031-12-30') result",[today]))[0].result.goals.find(g=>g.goal==='price');
   assert.equal(priced.target,rate===null?null:rate==='0'?'500000000':'608326451');
  }
  await query("insert into categories(id,name) values ('FOOD','Food & Beverage')");
  await query("insert into categories(id,name,parent) values ('MEAL','Meals','FOOD')");
  await query("insert into workbook_imports(digest,as_of,opening_date) values ('synthetic-p4',$1,'2026-11-30')",[today]);
  await query(`insert into routine_rules(source_id,effective,category,method,unit,quantity,unit_price,baseline,pool_id)
   values ('daily-meal','2026-12-01','MEAL','daily','day',1,75000,0,'MEAL'),
          ('duplicate-delivery','2026-12-01','FDLY','daily','day',1,75000,0,'MEAL')`);
  await tx({kind:'expense',from:'cash',date:today,amount:'80000',category:'MEAL'});
  await tx({kind:'expense',from:'cash',date:today,amount:'40000',category:'FDLY'});
  await tx({kind:'refund',to:'cash',date:today,amount:'10000',category:'FDLY'});
  const pooled=await query("select category,budget::text,spent::text from routine_calendar($1,$1)",[today]);
  assert.deepEqual(pooled,[{category:'MEAL',budget:'2325000',spent:'110000'}]);

 }finally{await db.close()}
});
