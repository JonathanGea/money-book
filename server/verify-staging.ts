import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {PGlite} from '@electric-sql/pglite';
import {stageWorkbook} from './workbook-staging.ts';
import {migrate} from './migrations.ts';

const db=new PGlite(process.env.MONEYBOOK_VERIFY_STAGING??'private-data/workbook-staging-v3');
try{
 await migrate(db);
 const source=JSON.parse(await readFile('private-data/workbook.json','utf8'));
 const scalar=async(sql:string,args:any[]=[]) => (await db.query(sql,args)).rows[0] as any;
 const cardinality=()=>scalar(`select (select count(*) from journals) journals,
   (select count(*) from workbook_rows) source_rows,(select count(*) from valuations) valuations,
   (select count(*) from forecast_items) forecast_items`);
 const before=await cardinality();
 const importResult=await stageWorkbook(db,source);
 assert.equal(importResult.core.applied,true);
 assert.deepEqual(await cardinality(),before);
 assert.equal(importResult.normalized?.routine.exact,38);
 assert.equal(importResult.normalized?.currentMonthPools.exact,14);
 assert.equal(importResult.normalized?.investments.displayPrecision,11);
 assert.equal(importResult.normalized?.events.amountsExact,3);
 assert.equal(importResult.normalized?.arisanOpeningExact,true);
 assert.equal(importResult.normalized?.unbalancedJournals,0);
 const {today}=await scalar('select max(as_of)::text today from workbook_imports');
 const year=Number(today.slice(0,4))+1;
 const capEnd=`${year}-12-31`;
 const days=(await db.query(`select day::text, count(*) over () count
   from auto_forecast($1,$2) where ref like 'event:%' order by day`,[today,capEnd])).rows as any[];
 assert.ok(days.some(x=>x.day.startsWith(year+'-01')));
 assert.ok(days.some(x=>x.day.startsWith(year+'-03')));
 const test=await scalar(`with baseline as (select * from forecast_balance($1,$2,false)), extra as
   (select * from forecast_balance($1,$2,true)), extras as (
    select coalesce(sum(amount),0) amount from forecast_items where optional and settled_by is null and on_date>$1 and on_date<=$2
   ) select ((select balance from extra order by day desc limit 1)-(select balance from baseline order by day desc limit 1))=extras.amount
   as extra_exact,(select count(*) from baseline where is_lowest)=1 lowest_unambiguous,
   (select count(*) from auto_forecast($1,$2) where ref like 'salary:%') salary_dates, extras.amount<>0 has_additional_income
   from extras`,[today,capEnd]);
 assert.equal(test.extra_exact,true);
 assert.equal(test.lowest_unambiguous,true);
 const snapshot=await scalar(`with source as (
   select d.* from source_forecast_days d join workbook_imports b using(digest)
   where b.as_of=$1::date and d.forecast_cash is not null
  ), horizon as (
   select f.* from forecast_balance($1,make_date(extract(year from $1::date)::int,12,31),false) f
  ), verified as (
   select o.day,round(o.forecast_cash,2)=round(coalesce((select sum(p.delta) from postings p join accounts a on a.id=p.account
   where a.kind in ('cash','bank','wallet') and p.on_date<=o.day),0),2) matches
   from source o where o.day<=$1::date
  )
  select (select count(*)::int from verified) actual_days,
   (select count(*)::int from verified where matches) actual_matches,
   (select count(*)::int from source where day>$1::date) forecast_days,
   (select count(*)::int from source o where o.day>$1::date and round(o.without_extra,2)=
     (select round(balance,2) from horizon h where h.day<=o.day order by h.day desc limit 1)) forecast_matches`,[today]);
 assert.equal(snapshot.actual_matches,snapshot.actual_days);
 assert.equal(snapshot.forecast_matches,snapshot.forecast_days);

 const archived=await scalar(`select count(*)::int rows,count(*) filter(where forecast_cash is not null)::int computed
  from source_forecast_days`);
 console.log(JSON.stringify({lookup:'Private PostgreSQL staging',repeatUnchanged:true,calendarAndLedger:importResult.normalized,
  trips:{paymentDates:[...new Set(days.map(x=>x.day.slice(0,7)))]},forecast:{...test,...snapshot,sourceDays:archived.rows,sourceComputedDays:archived.computed}},null,2));
}finally{await db.close()}
