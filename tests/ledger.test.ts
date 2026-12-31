import {test} from 'node:test';
import assert from 'node:assert/strict';
import { openDatabase } from '../server/db.ts';
import { makeApp } from '../server/app.ts';

test('balanced ledger, exact amounts, version audit and idempotency',async()=>{
 const db=await openDatabase('memory://');
 try{
  const make=async (body,ref,target=null,revision=null)=>(await db.query('select record_transaction($1::jsonb,$2,$3,$4,$5) id',[JSON.stringify(body),'test',ref,target,revision])).rows[0].id;
  const purchase={date:'2026-12-27',kind:'expense',from:'card',amount:'11.23',category:'meals'};
  const id=await make(purchase,'purchase');
  assert.equal(await make(purchase,'purchase'),id);
  await assert.rejects(make({...purchase,amount:'9'},'purchase'),/Reference already used/);
  await make({...purchase,amount:'15.12'},'edit',id,1);
  await assert.rejects(make(purchase,'stale',id,1),/Transaction changed/);
  const prior=(await db.query('select balance from account_balances where id=$1',['card'])).rows[0].balance;
  await make({date:purchase.date,kind:'card_payment',from:'bank',to:'card',amount:'15.12'},'repay');
  const after=(await db.query('select balance from account_balances where id=$1',['card'])).rows[0].balance;
  assert.equal(Number(after)-Number(prior)>15.11,true);
  await make({date:purchase.date,kind:'refund',to:'card',amount:'2.01',category:'meals'},'refund');
  await make({date:purchase.date,kind:'arisan_contribution',from:'bank',to:'arisan',amount:'1000'},'contribution');
  await make({date:purchase.date,kind:'arisan_payout',from:'arisan',to:'bank',amount:'1000'},'payout');
  await make({date:purchase.date,kind:'investment_buy',from:'bank',to:'portfolio',amount:'500'},'buy');
  await make({date:purchase.date,kind:'dividend',to:'bank',amount:'27.30'},'dividend');
  await make({date:purchase.date,kind:'investment_sell',from:'portfolio',to:'bank',amount:'340',cost_basis:'300'},'partial-sale');
  assert.equal(Number((await db.query("select realized from investment_returns where account='portfolio'")).rows[0].realized),40);
  assert.equal(Number((await db.query("select balance from account_balances where id='portfolio'")).rows[0].balance),11200200);

  assert.equal((await db.query('select count(*)::int n from (select id from postings group by id having sum(delta)<>0) t')).rows[0].n,0);
  assert.equal((await db.query('select count(*)::int n from journal_audit where journal_id=$1',[id])).rows[0].n,2);
  assert.deepEqual((await db.query("select sum(spending)::text spending,sum(earnings)::text earnings from activity where source='test'")).rows[0],{spending:'13.11',earnings:'27.30'});
 }finally{await db.close()}
});

test('API overview, visible expense correction, filters and pagination',async()=>{
 const app=await makeApp('memory://');
 try{
  const overview=await app.inject('/api/overview?month=2026-12');
  assert.equal(overview.statusCode,200,overview.body);
  assert.equal(overview.json().demo,true);
  assert.equal(overview.json().budgets.length,5);
  const payload={ref:'api-transfer',date:'2026-12-28',kind:'transfer',from:'bank',to:'wallet',amount:'41.19',note:'API transfer'};
  const transfer=await app.inject({method:'POST',url:'/api/transactions',payload});
  assert.equal(transfer.statusCode,200,transfer.body);
  const filtered=await app.inject('/api/transactions?account=wallet&search=API');
  assert.equal(filtered.json().length,1);
  assert.equal(String(filtered.json()[0].amount),'41.19');
  const limited=await app.inject('/api/transactions?offset=1000');
  assert.equal(limited.json().length,0);
  const version={category:'coffee',effective:'2027-01-01',amount:'700000',mode:'daily'};
  assert.equal((await app.inject({method:'POST',url:'/api/budgets',payload:version})).statusCode,200);
  assert.equal((await app.inject({method:'POST',url:'/api/budgets',payload:version})).statusCode,409);
  assert.equal((await app.inject('/api/overview?month=2026-12')).json().budgets.find(x=>x.category==='coffee').amount,'600000');
 }finally{await app.close()}
});

test('overlapping event dates only pause daily accrual once and earmarked spend stays in its plan',async()=>{
 const app=await makeApp('memory://');
 try{
  const overview=async()=> (await app.inject('/api/overview?month=2026-12')).json();
  const before=await overview();
  const coffee=x=>Number(x.budgets.find(b=>b.category==='coffee').safe);
  const post=(route,payload)=>app.inject({method:'POST',url:'/api/'+route,payload});
  const first={id:'overlap-first',name:'First',kind:'event',starts:'2026-12-05',ends:'2026-12-07',budget:'100000',pause_daily:true};
  const second={...first,id:'overlap-second',name:'Second',starts:'2026-12-06',ends:'2026-12-07'};
  assert.equal((await post('plans',first)).statusCode,200);
  const afterOne=await overview();
  assert.ok(coffee(afterOne)<coffee(before));
  assert.equal((await post('plans',second)).statusCode,200);
  assert.equal(coffee(await overview()),coffee(afterOne));
  assert.equal((await post('transactions',{ref:'tagged',date:'2026-12-04',kind:'expense',from:'bank',category:'coffee',amount:'25000',plan:first.id})).statusCode,200);
  const tagged=await overview();
  assert.equal(coffee(tagged),coffee(afterOne));
  assert.equal(Number(tagged.plans.find(p=>p.id===first.id).spent),25000);
  const forecast={date:before.today,title:'Optional payment',amount:'-1000',optional:true};
  assert.equal((await post('forecast',forecast)).statusCode,200);
  assert.equal((await overview()).forecast.find(f=>f.title===forecast.title).optional,true);
 }finally{await app.close()}
});

test('20000 synthetic postings preserve exact totals and use bounded journal lookup',async t=>{
 const db=await openDatabase('memory://');
 try{
  const start=performance.now();
  for(let batch=0;batch<10000;batch+=500) await db.query(`select record_transaction(
    jsonb_build_object('kind','transfer','date',date '2026-01-01'+(n%350),'from','bank','to','wallet','amount',(n%911+0.11)::text),
    'scale','transfer-'||n)
    from generate_series($1::int,$2::int) n`,[batch+1,batch+500]);
  const insertTime=performance.now()-start;
  const begin=performance.now();
  const page=await db.query('select id from journals where on_date <= $1 order by on_date desc,id desc limit 51 offset 5000',['2026-12-29']);
  const pageTime=performance.now()-begin;
  assert.equal(page.rows.length,51);
  const checks=await db.query("select count(*)::int n,sum(delta)::text total from postings p join journals j on j.id=p.id where j.source='scale'");
  assert.equal(checks.rows[0].n,20000);
  assert.equal(checks.rows[0].total,'0.00');
  t.diagnostic(`10000 writes in ${Math.round(insertTime)} ms, 51 IDs at offset 5000 in ${Math.round(pageTime)} ms (PGlite)`);
 }finally{await db.close()}
});

test('private staging import rolls back by default and is idempotent on an explicit core apply',async()=>{
 const {importWorkbook}=await import('../server/import-workbook.ts');
 const db=await openDatabase('memory://');
 const a=[];
 a[1]='LOCAL-1';a[2]='Synthetic source bank';a[3]='Bank';a[5]='2050.15';a[7]=true;a[15]='2000.05';
 const c=[];
 c[1]='LOCAL-C';c[2]='Test expense';c[4]=true;
 const r=[];
 r[1]='2026-12-28';r[2]='Expense';r[6]='50.10';r[13]='LOCAL-1';r[21]='OK';r[22]='LOCAL-C';
 const source={Accounts:[a],'Master Data':[c],Transactions:[r]};
 try{
  const dry=await importWorkbook(db,source,'2026-12-27');
  assert.equal(dry.applied,false);
  assert.equal(dry.reconciliation[0].matches,true);
  assert.equal((await db.query("select id from accounts where id='LOCAL-1'")).rows.length,0);
  assert.equal((await importWorkbook(db,source,'2026-12-27',true)).applied,true);
  assert.equal((await importWorkbook(db,source,'2026-12-27',true)).applied,true);
  assert.equal((await db.query("select id from journals where source='import'")).rows.length,2);
 }finally{await db.close()}
});

test('production denies anonymous reports and sets a secure owner session cookie',async()=>{
 const token='test-value-only-for-local-owner-session';
 process.env.DATABASE_URL='postgresql://example:example@127.0.0.1:3999/never-used';
 process.env.OWNER_ACCESS_TOKEN=token;
 const app=await makeApp();
 try{
  const denied=await app.inject('/api/overview');
  assert.equal(denied.statusCode,401);
  assert.equal((await app.inject('/')).statusCode,302);
  const response=await app.inject({method:'POST',url:'/login',headers:{'content-type':'application/x-www-form-urlencoded'},payload:new URLSearchParams({token}).toString()});
  assert.equal(response.statusCode,303);
  const cookie=String(response.headers['set-cookie']);
  assert.match(cookie,/Secure; HttpOnly; SameSite=Strict/);
  assert.equal((await app.inject({url:'/',headers:{cookie:cookie.split(';')[0]}})).statusCode,200);
 }finally{
  await app.close();
  delete process.env.DATABASE_URL;
  delete process.env.OWNER_ACCESS_TOKEN;
 }
});

test('forecast balance keeps baseline, optional income, and the earliest low exact',async()=>{
 const app=await makeApp('memory://');
 try{
  const overview=(await app.inject('/api/overview')).json();
  assert.equal(overview.demo,true);
  const year=String(Number(overview.today.slice(0,4))+1);
  const base=(await app.inject('/api/forecast-balance?year='+year)).json();
  const plus=(await app.inject('/api/forecast-balance?year='+year+'&extra=true')).json();
  assert.ok(base.length>=3);
  assert.equal(base.filter(x=>x.is_lowest).length,1);
  assert.equal(Number(plus.at(-1).balance)-Number(base.at(-1).balance),1200000);
  assert.equal(base.find(x=>x.is_lowest).day,'2027-01-17');
 }finally{await app.close()}
});

test('database group roles restrict Dot to the journal function and read-only reporting',async()=>{
 const {readFile}=await import('node:fs/promises');
 const {PGlite}=await import('@electric-sql/pglite');
 const {migrate}=await import('../server/migrations.ts');
 const db=new PGlite('memory://');
 try{
  await db.exec('create role anon nologin; create role authenticated nologin');
  await migrate(db);
  await db.exec(await readFile(new URL('../db/demo.sql',import.meta.url),'utf8'));
  await db.exec(await readFile(new URL('../db/bootstrap/roles.sql',import.meta.url),'utf8'));
  await db.exec('set role anon');
  await assert.rejects(db.query('select * from account_balances'),/permission denied/);
  await db.exec('reset role; set role moneybook_dot');
  assert.equal((await db.query('select * from account_balances')).rows.length,6);
  await assert.rejects(db.query("update accounts set name='Unauthorized' where id='bank'"),/permission denied/);
  await assert.rejects(db.query("select record_transaction('{}','import','unknown')"),/permission denied/);
  const {rows}=await db.query('select record_dot_transaction($1::jsonb,$2) id',[
   JSON.stringify({kind:'expense',from:'bank',category:'coffee',date:'2026-12-29',amount:'10.23'}),'test-dot-transaction']);
  assert.ok(rows[0].id);
  assert.equal((await db.query("select source from activity where id=$1",[(rows[0] as any).id])).rows[0].source,'dot');
 }finally{await db.close()}
});

test('production pg adapter runs migrations and serves a gated API over the PostgreSQL protocol',async()=>{
 const {PGlite}=await import('@electric-sql/pglite');
 const {PGLiteSocketServer}=await import('@electric-sql/pglite-socket');
 const {default:pg}=await import('pg');
 const {migrate}=await import('../server/migrations.ts');
 const {readFile}=await import('node:fs/promises');
 const database=new PGlite('memory://');
 const listener=new PGLiteSocketServer({db:database,port:0,host:'127.0.0.1',maxConnections:24});
 await listener.start();
 const uri='postgresql://postgres@'+listener.getServerConn()+'/postgres';
 const admin=new pg.Client({connectionString:uri,connectionTimeoutMillis:5000});
 let app;
 try{
  await admin.connect();
  await migrate(admin);
  await migrate(admin);
  await admin.query(await readFile(new URL('../db/demo.sql',import.meta.url),'utf8'));
  process.env.DATABASE_URL=uri;
  process.env.OWNER_ACCESS_TOKEN='local-test-value-owner-token-never-used-in-production';
  app=await makeApp();
  const login=await app.inject({method:'POST',url:'/login',headers:{'content-type':'application/x-www-form-urlencoded'},payload:new URLSearchParams({token:process.env.OWNER_ACCESS_TOKEN}).toString()});
  const cookie=String(login.headers['set-cookie']).split(';')[0];
  const report=await app.inject({url:'/api/overview',headers:{cookie}});
  assert.equal(report.statusCode,200,report.body);
  assert.equal(report.json().demo,false);
  assert.equal(report.json().accounts.length,6);
  const recorded=await app.inject({method:'POST',url:'/api/transactions',headers:{cookie},payload:{
   ref:'protocol-expense',kind:'expense',date:'2026-12-29',from:'bank',category:'coffee',amount:'25.42'
  }});
  assert.equal(recorded.statusCode,200,recorded.body);
 }finally{
  if(app) await app.close();
  await admin.end();
  await listener.stop();
  await database.close();
  delete process.env.DATABASE_URL;
  delete process.env.OWNER_ACCESS_TOKEN;
 }
});

test('receivable loans, dated openings and settlement preserve cash, asset and income boundaries',async()=>{
 const db=await openDatabase('memory://');
 const row=async(sql,args=[]) => (await db.query(sql,args)).rows[0];
 const record=async(p,ref)=>row('select record_receivable($1::jsonb,$2) id',[JSON.stringify(p),ref]);
 const cash=async()=>Number((await row("select sum(balance) total from account_balances where kind in ('cash','bank','wallet')")).total);
 try{
  const start=await cash();
  const loan={action:'lend',date:'2026-12-28',person:'Demo counterparty',amount:'1000.25',account:'bank',due:'2027-01-12',forecast:true};
  const {id}=await record(loan,'receivable-loan');
  assert.equal((await record(loan,'receivable-loan')).id,id);
  await assert.rejects(record({...loan,amount:'1000.24'},'receivable-loan'),/Reference already used/);
  const claim=await row("select * from receivable_overview where name='Demo counterparty'");
  assert.equal(claim.outstanding,'1000.25');
  assert.equal(Math.round((start-await cash())*100),100025);
  const partial={action:'collect',claim:claim.id,amount:'300.10',account:'wallet',date:'2026-12-29'};
  await record(partial,'receivable-partial');
  assert.deepEqual(await row('select outstanding,status from receivable_overview where id=$1',[claim.id]),{outstanding:'700.15',status:'Partially paid'});
  await assert.rejects(record({...partial,amount:'701'},'receivable-overpay'),/exceeds outstanding/);
  await assert.rejects(record({...partial,date:'2026-12-27'},'receivable-before-loan'),/valid date/);
  const compare=await row(`select
   (select balance from forecast_balance('2026-12-29','2027-01-31',true) order by day desc limit 1)-
   (select balance from forecast_balance('2026-12-29','2027-01-31',false) order by day desc limit 1) extra`);
  assert.equal(Number(compare.extra),700.15);
  await record({...partial,amount:'700.15'},'receivable-full');
  assert.equal((await row('select status from receivable_overview where id=$1',[claim.id])).status,'Settled');
  assert.equal(await cash(),start);
  await record({action:'opening',date:'2026-12-01',person:'Older counterparty',amount:'800.55'},'receivable-opening');
  assert.equal((await row("select outstanding from receivable_overview where name='Older counterparty'")).outstanding,'800.55');
  assert.equal(await cash(),start);
  const flows=await row("select sum(spending)::int spending,sum(earnings)::int earnings from activity where source='receivables'");
  assert.deepEqual(flows,{spending:0,earnings:0});
 }finally{await db.close()}
});

test('split credit card expense reports only personal consumption and write-off does not change cash',async()=>{
 const db=await openDatabase('memory://');
 const row=async(sql,args=[]) => (await db.query(sql,args)).rows[0];
 const record=async(p,ref)=>row('select record_receivable($1::jsonb,$2) id',[JSON.stringify(p),ref]);
 const snapshot=async()=>row(`select sum(balance) filter(where kind in ('bank','cash','wallet'))::text cash,
  sum(balance) filter(where kind='credit')::text card,sum(balance)::text net from account_balances`);
 try{
  const start=await snapshot();
  const split={action:'split',date:'2026-12-29',person:'Group participant',amount:'243.56',recoverable:'160.24',category:'meals',account:'card',plan:'retreat'};
  const {id}=await record(split,'shared-card-expense');
  assert.equal((await row('select spending from activity where id=$1',[id])).spending,'83.32');
  assert.equal((await row("select sum(spending)::text amount from activity where plan='retreat'")).amount,'83.32');
  const claim=await row("select * from receivable_overview where name='Group participant'");
  assert.equal(claim.outstanding,'160.24');
  const post=await snapshot();
  assert.equal(post.cash,start.cash);
  assert.equal(Math.round((Number(start.card)-Number(post.card))*100),24356);
  assert.equal(Math.round((Number(start.net)-Number(post.net))*100),8332);
  await db.query('select record_transaction($1::jsonb,$2,$3)',[JSON.stringify({kind:'card_payment',date:'2026-12-29',from:'bank',to:'card',amount:'243.56'}),'test','split-repay']);
  const paid=await snapshot();
  assert.equal(Number(paid.card),Number(start.card));
  await record({action:'write_off',claim:claim.id,amount:'160.24',date:'2026-12-29'},'shared-writeoff');
  const closed=await snapshot();
  assert.equal(Number(closed.cash),Number(paid.cash));
  assert.equal(Math.round((Number(paid.net)-Number(closed.net))*100),16024);
  assert.equal((await row('select status from receivable_overview where id=$1',[claim.id])).status,'Written off');
  assert.deepEqual(await row("select count(*)::int invalid from (select id from postings group by id having sum(delta)<>0) x"),{invalid:0});
 }finally{await db.close()}
});

test('Pocket acceptance reconciles a coffee split, partial collection, same-ref retry and gross annual donation',async()=>{
 const {PGlite}=await import('@electric-sql/pglite');
 const {migrate}=await import('../server/migrations.ts');
 const db=new PGlite('memory://');
 try{
  await migrate(db);
  await db.exec("insert into accounts(id,name,kind) values ('test-bank','Test bank','bank');insert into categories values('coffee','Coffee',null,false),('gifts','Social & Gifts',null,false)");
  const row=async(s,p=[])=>(await db.query(s,p)).rows[0];
  const tx=(p,ref)=>row("select record_transaction($1::jsonb,'import',$2) id",[JSON.stringify(p),ref]);
  const rc=(p,ref)=>row("select record_receivable($1::jsonb,$2) id",[JSON.stringify(p),ref]);
  const total=()=>row(`select coalesce(sum(balance) filter(where kind='bank'),0)::int cash,
    coalesce(sum(balance) filter(where kind='receivable'),0)::int receivable,sum(balance)::int net
    from account_balances`);
  const day='2026-12-29';
  await tx({kind:'opening',date:'2026-12-01',to:'test-bank',amount:'1000000'},'scenario-opening');
  await rc({action:'split',account:'test-bank',person:'Synthetic friend',category:'coffee',date:day,amount:'50000',recoverable:'25000'},'scenario-coffee');
  assert.deepEqual(await total(),{cash:950000,receivable:25000,net:975000});
  const {id}=await row('select id from receivable_overview');
  const collection={action:'collect',claim:id,account:'test-bank',date:day,amount:'10000'};
  assert.deepEqual(await rc(collection,'scenario-collect'),await rc(collection,'scenario-collect'));
  assert.deepEqual(await total(),{cash:960000,receivable:15000,net:975000});
  assert.deepEqual(await row("select sum(spending)::int spending,sum(earnings)::int earnings from activity"),{spending:25000,earnings:0});
  await tx({kind:'expense',from:'test-bank',category:'gifts',date:day,amount:'252500',scope:'Annual',budget_category:'gifts',note:'Donation plus transfer fee'},'scenario-donation');
  assert.deepEqual(await total(),{cash:707500,receivable:15000,net:722500});
  assert.equal((await row("select sum(spending)::int spent from activity where details->>'scope'='Annual'")).spent,252500);
 }finally{await db.close()}
});

test('forecast only suppresses an obligation while its explicitly matched cash posting remains valid',async()=>{
 const app=await makeApp('memory://');
 try{
  const current=(await app.inject('/api/overview')).json().today;
  const planned=new Date(current+'T00:00:00Z');
  planned.setUTCDate(planned.getUTCDate()+2);
  const date=planned.toISOString().slice(0,10);
  const expense={date:current,kind:'expense',from:'bank',category:'meals',amount:'500000.25',note:'Matched merchant'};
  const record=payload=>app.inject({method:'POST',url:'/api/transactions',payload});
  const submit=payload=>app.inject({method:'POST',url:'/api/forecast',payload});
  const entry=(await record({...expense,ref:'forecast-purpose-expense'})).json();
  const income=(await record({date:current,kind:'income',to:'bank',amount:expense.amount,note:'Unrelated income',ref:'forecast-purpose-income'})).json();
  const base={date,title:'Verified forecast match',amount:'-'+expense.amount,optional:false};
  const matching=(await app.inject('/api/forecast-matches?'+new URLSearchParams({date,amount:base.amount}))).json();
  assert.deepEqual(matching.map(t=>t.id),[String(entry.id)]);
  assert.equal((await submit({...base,settled_by:income.id})).statusCode,400);
  assert.equal((await submit({...base,settled_by:entry.id,amount:'-99.50'})).statusCode,400);
  assert.equal((await submit({...base,settled_by:entry.id})).statusCode,200);
  assert.equal((await submit({...base,title:'duplicate',settled_by:entry.id})).statusCode,409);
  const scheduled=async()=>(await app.inject('/api/overview')).json().forecast.find(f=>f.title===base.title);
  assert.equal((await scheduled()).settlement_valid,true);
  assert.equal((await record({...expense,amount:'499000.25',ref:'forecast-purpose-correction',target:entry.id,revision:1})).statusCode,200);
  assert.equal((await scheduled()).settlement_valid,false);
 }finally{await app.close()}
});
