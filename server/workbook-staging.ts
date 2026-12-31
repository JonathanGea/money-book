import { readFile, mkdir, realpath } from 'node:fs/promises';
import { resolve, sep } from 'node:path';
import { createHash } from 'node:crypto';
import { PGlite } from '@electric-sql/pglite';
import pg from 'pg';
import { migrate } from './migrations.ts';
import { importWorkbook } from './import-workbook.ts';

type Cell=string|number|boolean|null|undefined;
type Row=Cell[];
type Book=Record<string,Row[]>;
type DB={query:(sql:string,params?:any[])=>Promise<{rows:any[]}>};
const t=(v:Cell)=>String(v??'').trim();
const n=(v:Cell)=>typeof v==='number'&&Number.isFinite(v)?String(v):null;
const d=(v:Cell)=>typeof v==='number'&&Number.isInteger(v)&&v>0?
 new Date(Date.UTC(1899,11,30)+v*86400000).toISOString().slice(0,10):
 /^\d{4}-\d{2}-\d{2}$/.test(t(v))?t(v):null;
const iso=(ym:number,month=1,day=1)=>`${ym}-${String(month).padStart(2,'0')}-${String(day).padStart(2,'0')}`;
const yesterday=(day:string)=>new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
const numericRow=(r:Row,j:number)=>n(r[j])!==null;
const field=(book:Book,label:string)=>book.Settings?.find(r=>r[1]===label)?.[2];

async function normalize(db:DB,book:Book,digest:string,asOf:string,opening:string){
 const q=(s:string,p:any[]=[])=>db.query(s,p);
 const count=async(s:string,p:any[]=[])=>Number((await q(s,p)).rows[0].n);
 const key=(r:Row)=>t(r[1]);

 await q('insert into workbook_imports(digest,as_of,opening_date) values($1,$2,$3) on conflict do nothing',[digest,asOf,opening]);
 for(const [tab,rows] of Object.entries(book)){
  await q(`insert into workbook_rows(digest,tab,row_number,cells)
   select $1,$2,ordinality,value from jsonb_array_elements($3::jsonb) with ordinality on conflict do nothing`,
   [digest,tab,JSON.stringify(rows)]);
 }
 const actualAccounts=book.Accounts.filter(r=>typeof r[5]==='number'&&typeof r[15]==='number'&&t(r[1]));
 for(const r of actualAccounts){
  await q('update accounts set statement_day=$2,due_day=$3 where id=$1',[key(r),r[13]||null,r[14]||null]);
  const reported=r[3]==='Credit Card'?'-'+t(r[15]).replace(/^-/,''):t(r[15]);
  await q('insert into snapshots values($1,$2,$3,$4) on conflict do nothing',[key(r),asOf,reported,r[6]===true]);
  if(r[3]==='Credit Card')await q(`insert into card_statement_estimates(account,as_of,statement_date,statement_due,statement_left,unbilled,unbilled_due)
   values($1,$2,$3,$4,$5,$6,$7) on conflict do nothing`,[key(r),asOf,d(r[10]),d(r[23])??d(r[12]),n(r[16]),n(r[17]),d(r[24])]);
 }
 const labels=new Map<string,string>();
 for(const {id,name} of (await q('select id,name from categories')).rows){
  labels.set(id,id);labels.set(name,id);labels.set(name+' ['+id+']',id);
 }
 const category=(label:Cell)=>labels.get(t(label))??labels.get(t(label).match(/\[([^\]]+)\]$/)?.[1]??'');
 const routine=book['Routine Budget'].filter((r,i)=>i>=25&&r[1]&&numericRow(r,7)&&d(r[8]));
 const ruleConflicts:string[]=[];
 for(const r of routine){
  const cat=category(r[2])??category(r[15]);
  if(!cat){ruleConflicts.push(key(r));continue;}
  await q(`insert into routine_rules(source_id,effective,expires,category,method,unit,quantity,unit_price,baseline,due_day,pool_id,essential_fraction)
   values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) on conflict do nothing`,
   [key(r),d(r[8]),d(r[9]),cat,t(r[11]).toLowerCase(),t(r[5]),n(r[4])??0,n(r[6])??0,n(r[7]),n(r[10]),t(r[14])||null,n(r[16])]);
 }
 const caps=book['Annual Spending Budget'].filter((r,i)=>i>=25&&r[1]&&numericRow(r,2)&&numericRow(r,10));
 for(const r of caps){
  const cat=category(r[8]);
  if(!cat)throw new Error('Unknown annual category');
  await q('insert into annual_caps values($1,$2,$3,$4) on conflict do nothing',[r[10],cat,n(r[2]),d(r[12])]);
 }
 let undatedEvents=0;
 for(const r of book.Events.filter((r,i)=>i>=25&&r[1]&&r[2]&&numericRow(r,7))){
  const s=d(r[4]), e=d(r[5]), pay=d(r[6]), parent=category(r[15])??category(r[3]);
  if(s&&e){
   await q('update plans set source_payment_date=$2,source_annual_category=$3 where id=$1',[key(r),pay,parent??null]);
  }else if(pay){
   await q(`insert into plans(id,name,kind,starts,ends,budget,source_payment_date,source_annual_category,source_undated)
     values($1,$2,'event',$3,$3,$4,$3,$5,true) on conflict do nothing`,[key(r),t(r[2]),pay,n(r[7]),parent??null]);
   undatedEvents++;
  }else{undatedEvents++}
 }
 const tracked=book.Investments.filter((r,i)=>i>=7&&i<209&&r[1]&&r[2]&&numericRow(r,7)&&numericRow(r,10));
 const investments:{basis:boolean,market:boolean,pnl:boolean,pnl_display:boolean}[]=[];
 for(const r of tracked){
  const id=key(r);
  await q("insert into accounts(id,name,kind) values($1,$2,'investment') on conflict do nothing",[id,t(r[2])]);
  if(Number(r[7])>0)await q("select record_transaction($1::jsonb,'import',$2)",[JSON.stringify({date:opening,kind:'opening',to:id,amount:n(r[7])}),'investment-opening:'+id]);
  const asAt=d(r[9]);
  if(asAt) await q('insert into valuations(account,on_date,value,units,verified) values($1,$2,$3,$4,false) on conflict do nothing',[id,asAt,n(r[10]),n(r[22])]);
  const {rows}=await q(`select
     (select balance from account_balances where id=$1) = $2::numeric basis,
     (select value from valuations where account=$1 and on_date=$5::date) = $3::numeric market,
     (select value from valuations where account=$1 and on_date=$5::date)-$2::numeric = $4::numeric pnl,
     round((select value from valuations where account=$1 and on_date=$5::date)-$2::numeric,2)=round($4::numeric,2) pnl_display`,
     [id,n(r[7]),n(r[10]),n(r[12]),asAt]);
  investments.push(rows[0]);
 }
 const arisanPaid=n(field(book,'Opening Arisan Paid (Rp)'));
 const arisanReceived=n(field(book,'Opening Arisan Received (Rp)'));
 let arisanMatches=null;
 if(arisanPaid!==null&&arisanReceived!==null){
  const id='opening-arisan';
  await q("insert into accounts(id,name,kind) values($1,'Arisan','arisan') on conflict do nothing",[id]);
  await q('insert into source_arisan_opening values($1,$2,$3,$4,$5,$6) on conflict do nothing',[id,field(book,'Opening Arisan Payment Rounds')??null,arisanPaid,arisanReceived,field(book,'Arisan Slots')??null,field(book,'Opening Arisan Payouts (count)')??null]);
  const amount=(await q('select abs($1::numeric-$2::numeric)::text amount,($1::numeric >= $2::numeric) asset',[arisanPaid,arisanReceived])).rows[0];
  if(Number(amount.amount)!==0) await q("select record_transaction($1::jsonb,'import',$2)",[JSON.stringify({date:opening,kind:'opening',amount:amount.amount,...(amount.asset?{to:id}:{from:id,side:'credit'})}),'arisan-opening']);
  const slotCount=Number(field(book,'Arisan Slots')??0);
  if(Number.isInteger(slotCount)&&slotCount>0&&slotCount<=100){
   await q(`insert into arisan_slots(id,account,name) select $1||'-'||i,$1,'Slot '||i from generate_series(1,$2::int) i on conflict do nothing`,[id,slotCount]);
  }
  arisanMatches=(await q('select (select balance from account_balances where id=$1) = $2::numeric-$3::numeric matches',[id,arisanPaid,arisanReceived])).rows[0].matches;
 }
 const years=book.Settings.filter((r,i)=>i>=7&&Number(r[4])>=2000&&Number(r[4])<=2100&&numericRow(r,5));
 for(const r of years) await q('insert into source_year_settings values($1,$2,$3,$4,$5,$6,$7,$8,$9) on conflict do nothing',[r[4],n(r[5]),n(r[6]),n(r[8]),n(r[9]),n(r[10]),n(r[11]),n(r[12]),n(r[13])]);
 const salaryCategory=(await q("select id from categories where lower(name) in ('salary','gaji','net salary') order by (parent is null),id limit 1")).rows[0]?.id;
 if(salaryCategory) await q("update source_year_settings set salary_category=$1 where salary_category is null",[salaryCategory]);
 for(const r of book.Settings.slice(5,43)){
  if(!t(r[1])||r[2]==null||r[2]==='')continue;
  await q('insert into owner_setting_versions values($1,$2,$3) on conflict do nothing',[t(r[1]),asOf,JSON.stringify(r[2])]);
 }
 const days=book.Forecast.filter((r,i)=>i>=7&&d(r[20])&&numericRow(r,30));
 for(const r of days)await q(`insert into source_forecast_days values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
   on conflict do nothing`,[digest,d(r[20]),n(r[21]),n(r[22]),n(r[23]),n(r[24]),n(r[25]),n(r[26]),n(r[27]),n(r[50]),n(r[28]),n(r[29]),n(r[30])]);
 const extras=book.Forecast.filter((r,i)=>i>=48&&d(r[1])&&numericRow(r,3)&&typeof r[4]==='boolean');
 for(const r of extras){
  const expected=d(r[1])!;
  if(!r[4]||expected<=asOf&&t(r[8]).startsWith('Past month')||!t(r[8]).startsWith('Expected')&&t(r[8])!=='Partial')continue;
  const ref='workbook-extra:'+createHash('sha256').update(JSON.stringify([expected,t(r[2]),t(r[10])])).digest('hex');
  const effective=d(r[9])??(expected>asOf?expected:new Date(Date.parse(asOf)+86400000).toISOString().slice(0,10));
  await q(`insert into forecast_items(on_date,title,amount,optional,source_ref)
    select $1,$2,greatest(0,$3::numeric-$4::numeric),true,$5
    where $3::numeric>$4::numeric on conflict(source_ref) do nothing`,[effective,t(r[2])||'Expected income',n(r[3]),n(r[6])??'0',ref]);
 }
 const exactCount=await count('select count(*) n from workbook_rows where digest=$1',[digest]);
 const journalOk=await count('select count(*) n from (select id from postings group by id having count(*)<2 or sum(delta)<>0) x');
 const routineExact=await count(`select count(*) n from routine_rules
   join jsonb_to_recordset($1::jsonb) as expected(id text, effective date, baseline numeric)
   on source_id=expected.id and routine_rules.effective=expected.effective and routine_rules.baseline=expected.baseline`,
   [JSON.stringify(routine.map(r=>({id:key(r),effective:d(r[8]),baseline:n(r[7])})))]);
 const annualExact=await count(`select count(*) n from annual_caps
   join jsonb_to_recordset($1::jsonb) as expected(year int,category text,amount numeric)
   using (year,category,amount)`,[JSON.stringify(caps.map(r=>({year:r[10],category:category(r[8]),amount:n(r[2])})))]);
 const month=asOf.slice(0,7)+'-01';
 const monthIndex=Number(asOf.slice(5,7))-1;
 const monthExpected=(book['Monthly Budget']??[]).slice(46,246)
   .filter(r=>r[17]&&numericRow(r,4+monthIndex)&&Number(r[4+monthIndex])!==0);
 const monthExact=await count(`select count(*) n from routine_calendar($1,$2) a
   join jsonb_to_recordset($3::jsonb) as expected(category text,budget numeric) using(category,budget)`,
   [month,asOf,JSON.stringify(monthExpected.map(r=>({category:r[17],budget:n(r[4+monthIndex])})))]);
 const eventAmounts=(book.Events??[]).filter((r,i)=>i>=25&&r[1]&&r[2]&&numericRow(r,7));
 const eventExact=await count(`select count(*) n from plans
  join jsonb_to_recordset($1::jsonb) as expected(id text,budget numeric) using(id,budget)`,
  [JSON.stringify(eventAmounts.map(r=>({id:r[1],budget:n(r[7])})))]);
 const actualInvestments=investments.filter(x=>x.basis&&x.market&&x.pnl===true).length;
 return {
  sourceTabs:Object.keys(book).length, sourceRows:exactCount,
  routine:{expected:routine.length,exact:routineExact,unmapped:ruleConflicts.length},annual:{expected:caps.length,exact:annualExact},
  currentMonthPools:{expected:monthExpected.length,exact:monthExact},
  events:{amountsExact:eventExact,dated:await count("select count(*) n from plans where kind='event' and not source_undated"),undated:undatedEvents},
  investments:{expected:tracked.length,exact:actualInvestments,displayPrecision:investments.filter(x=>x.basis&&x.market&&x.pnl_display).length,basis:investments.filter(x=>x.basis).length,market:investments.filter(x=>x.market).length},
  arisanOpeningExact:arisanMatches, yearSettings:years.length, forecastDays:days.length,
  additionalIncomeRows:extras.length, unbalancedJournals:journalOk
 };
}

export async function stageWorkbook(db:DB,book:Book){
 const digest=createHash('sha256').update(JSON.stringify(book)).digest('hex');
 const asOf=d(field(book,'As of Date'));
 const tracking=d(field(book,'Tracking Start Date'));
 if(!asOf||!tracking)throw new Error('Missing source as-of or tracking date');
 const opening=yesterday(tracking);
 await db.query('begin');
 try{
  const core=await importWorkbook(db,book,opening,true,asOf,false);
  if(!core.applied){await db.query('rollback');return {core};}
  const normalized=await normalize(db,book,digest,asOf,opening);
  const matches=normalized.unbalancedJournals===0 && normalized.routine.exact===normalized.routine.expected &&
   normalized.annual.exact===normalized.annual.expected && normalized.currentMonthPools.exact===normalized.currentMonthPools.expected &&
   normalized.investments.displayPrecision===normalized.investments.expected && normalized.arisanOpeningExact!==false;
  await db.query(matches?'commit':'rollback');
  return {core:{...core,applied:matches},normalized};
 }catch(error){await db.query('rollback');throw error}
}

if(import.meta.main){
 const [input,mode]=process.argv.slice(2);
 if(!input||!['--local','--postgres-staging'].includes(mode))throw new Error('Usage: node server/workbook-staging.ts workbook.json --local|--postgres-staging');
 const source=JSON.parse(await readFile(input,'utf8')) as Book;
 if(mode==='--local'){
  const ignored=resolve('private-data');
  await mkdir(ignored,{mode:0o700,recursive:true});
  if(await realpath(ignored)!==ignored||!resolve(input).startsWith(ignored+sep))throw new Error('Keep the workbook in private-data');
  const db=new PGlite(resolve(ignored,'workbook-staging-v3'));
  try{await migrate(db);console.log(JSON.stringify(await stageWorkbook(db,source),null,2))}
  catch(e){console.error('Staging failed:',(e as any).code??'validation');process.exitCode=1}
  finally{await db.close()}
 }else{
  if(!process.env.STAGING_DATABASE_URL)throw new Error('STAGING_DATABASE_URL is required');
  const db=new pg.Client({connectionString:process.env.STAGING_DATABASE_URL});
  await db.connect();
  try{await migrate(db);console.log(JSON.stringify(await stageWorkbook(db,source),null,2))}
  catch(e){console.error('Staging failed:',(e as any).code??'validation');process.exitCode=1}
  finally{await db.end()}
 }
}
