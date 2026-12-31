import {OCR_LIMIT,readReceiptImage} from './receipt-ocr.ts';
import Fastify from 'fastify';
import staticFiles from '@fastify/static';
import { randomUUID, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { openDatabase } from './db.ts';

interface SimulationOptions {
 asOf: string;
 localPreview?: boolean;
 writable?: boolean;
 seed: NonNullable<Parameters<typeof openDatabase>[1]>;
}

export async function makeApp(demoPath?: string, simulation?: SimulationOptions) {
 const demo = demoPath !== undefined;
 // Opt-in report clock only for the bundled synthetic dataset. No session or journal timestamps change.
 if (simulation && (!/^\d{4}-\d{2}-\d{2}$/.test(simulation.asOf) ||
     new Date(simulation.asOf).toISOString().slice(0,10)!==simulation.asOf)) {
  throw new Error('Invalid simulation cutoff');
 }
 const reportDay = simulation ? `date '${simulation.asOf}'` : demo && process.env.MONEYBOOK_FIXTURE_CLOCK==='1'
  ? "date '2026-12-30'" : "(now() at time zone 'Asia/Jakarta')::date";
 const pin = process.env.OWNER_ACCESS_TOKEN ?? '';
 const requiresLogin = !demo || (!!simulation && !simulation.localPreview);
 if (requiresLogin && pin.length < 32) throw new Error('OWNER_ACCESS_TOKEN requires at least 32 characters');
 const db = await openDatabase(demoPath, simulation?.seed);
 const app = Fastify({bodyLimit:32768});
 const sessions = new Map<string,number>();
 app.addHook('onClose',()=>db.close());
 app.addHook('onRequest',async (req,reply)=>{
  reply.header('Cache-Control','no-store').header('X-Content-Type-Options','nosniff');
  if (simulation && !simulation.writable && req.method!=='GET' && req.method!=='HEAD' &&
      !['/login','/api/goals/plan/what-if','/api/goals/plan/compare'].includes(req.url)) {
   return reply.code(403).send({error:'This simulation is a read-only dated snapshot'});
  }
  if (!requiresLogin || req.url === '/login') return;
  const key = /(?:^|;\s*)moneybook=([0-9a-f-]+)/.exec(req.headers.cookie ?? '')?.[1] ?? '';
  if ((sessions.get(key) ?? 0) > Date.now()) return;
  if (req.url.startsWith('/api/')) return reply.code(401).send({error:'Sign in required'});
  return reply.redirect('/login');
 });
 app.get('/login',async (_,reply)=>reply.type('text/html').send('<!doctype html><meta name="viewport" content="width=device-width"><title>Sign in · Moneybook</title><form method="post"><label>Access token <input name="token" type="password" required></label><button>Sign in</button></form>'));
 app.addContentTypeParser('application/x-www-form-urlencoded',{parseAs:'string'},(_,body,done)=>done(null,Object.fromEntries(new URLSearchParams(body as string))));
 let lockedUntil = 0;
 app.post('/login',async (req,reply)=>{
  if (!requiresLogin) return reply.redirect('/');
  if (Date.now() < lockedUntil) return reply.code(429).send('Wait a few seconds before trying again');
  lockedUntil = Date.now()+2000;
  const entered = Buffer.from(String((req.body as {token?:string})?.token ?? ''));
  const expected = Buffer.from(pin);
  if (entered.length!==expected.length || !timingSafeEqual(entered,expected)) return reply.code(401).send('Invalid access token');
  for (const [id,end] of sessions) if (end <= Date.now()) sessions.delete(id);
  const key=randomUUID();
  sessions.set(key,Date.now()+43200000);
  return reply.header('Set-Cookie',`moneybook=${key}; Path=/; Max-Age=43200; Secure; HttpOnly; SameSite=Strict`).code(303).redirect('/');
 });
 app.addContentTypeParser(['image/jpeg','image/png'],{parseAs:'buffer',bodyLimit:OCR_LIMIT},(_,body,done)=>done(null,body));
 app.post('/api/receipt-text',{bodyLimit:OCR_LIMIT},async(req,reply)=>{
  if(!Buffer.isBuffer(req.body))return reply.code(415).send({error:'Use a JPEG or PNG receipt photo'});
  try{return {text:await readReceiptImage(req.body)}}
  catch(error){return reply.code(422).send({error:(error as Error).message})}
 });
 app.get('/api/split-receipts',async()=>rows(`select b.id,b.journal,b.payload,b.replaces,b.reversal,
  (select coalesce(jsonb_agg(to_jsonb(r) order by r.name),'[]') from split_receipt_claims c
   join receivable_overview r on r.id=c.claim where c.receipt=b.id) claims
  from split_receipts b where b.reversal is null order by (b.payload->>'date')::date desc,b.created_at desc limit 100`));
 app.post('/api/split-receipts',async req=>{
  const {ref,...body}=req.body as Record<string,unknown>;
  const result=await rows('select record_split_receipt($1::jsonb,$2) id',[JSON.stringify(body),ref]);
  return result[0];
 });
 app.get('/api/health',()=>({ok:true,demo,...(simulation ? {simulation:true,asOf:simulation.asOf} : {})}));
 const rows = async (sql:string,args:unknown[]=[]) => (await db.query(sql,args)).rows;
 app.get<{Params:{account:string}}>('/api/reconciliation/:account',async (req,reply)=>{
  const result=await rows(`select reconciliation_report(id,${reportDay}) report from accounts where id=$1 and kind<>'system'`,[req.params.account]);
  return result[0]?.report??reply.code(404).send({error:'Account not found'});
 });
 app.post('/api/reconciliation',async req=>{
  return (await rows(`select reconciliation_record($1::jsonb,${reportDay}) ref`,[JSON.stringify(req.body)]))[0];
 });
 app.post('/api/reconciliation/corrections',async req=>{
  return (await rows(`select reconciliation_correct($1::jsonb,${reportDay}) result`,[JSON.stringify(req.body)]))[0].result;
 });
 app.post('/api/reconciliation/managed-reversals',async req=>{
  return (await rows(`select reverse_goal_cash_transfer($1::jsonb,${reportDay}) result`,[JSON.stringify(req.body??null)]))[0].result;
 });
 app.get<{Querystring:{start?:string,end?:string,basis?:string}}>('/api/insights/wealth-change',async (req,reply)=>{
  const {start,end,basis='conservative'}=req.query;
  if (!start||!end||!['conservative','nominal'].includes(basis)) return reply.code(400).send({error:'Choose start, end and reporting basis'});
  const [result]=await rows(`select case when $1::date<=$2::date and $2::date<=${reportDay}
   then wealth_change($1,$2,$3) end report`,[start,end,basis]);
  return result.report??reply.code(400).send({error:'Choose a valid historical date range'});
 });
 app.post('/api/goals/plan-settings',async req=>{
  return (await rows(`select goal_plan_settings($1::jsonb,${reportDay}) report`,[JSON.stringify(req.body)]))[0].report;
 });
 app.get<{Querystring:{through?:string}}>('/api/goals/plan',async req=>{
  return (await rows(`select goal_plan_report(${reportDay},coalesce($1::date,(${reportDay}+interval '1 year')::date)) report`,
   [req.query.through??null]))[0].report;
 });
 app.post<{Body:{through?:string,goals?:unknown[]}}>('/api/goals/plan/what-if',async req=>{
  return (await rows(`select goal_plan_report(${reportDay},coalesce($1::date,(${reportDay}+interval '1 year')::date),$2::jsonb) report`,
   [req.body?.through??null,JSON.stringify(req.body?.goals??[])]))[0].report;
 });
 app.post<{Body:{through?:string,goals?:unknown[],optionalIncome?:unknown[]}}>('/api/goals/plan/compare',async req=>{
  const {through,goals=[],optionalIncome=[]}=req.body??{};
  return (await rows(`select goal_plan_compare(${reportDay},coalesce($1::date,(${reportDay}+interval '1 year')::date),$2::jsonb,$3::jsonb) report`,
   [through??null,JSON.stringify(goals),JSON.stringify(optionalIncome)]))[0].report;
 });
 app.get<{Params:{subject:string}}>('/api/wealth/history/:subject',async req=>{
  return (await rows('select wealth_evidence_history($1) report',[req.params.subject]))[0].report;
 });
 app.get('/api/wealth',async (req,reply)=>{
  const {asOf,horizon,budgetCategory}=req.query as Record<string,string|undefined>;
  if ([asOf,horizon].some(day=>day!==undefined&&!/^\d{4}-\d{2}-\d{2}$/.test(day))) {
   return reply.code(400).send({error:'Use ISO dates'});
  }
  const result=await rows(`select case when d<=today and (h is null or h>=d and h<=d+366)
    then wealth_report(d,h,$3) end wealth from (
    select coalesce($1::date,${reportDay}) d,$2::date h,${reportDay} today
   ) dates`,[asOf??null,horizon??null,budgetCategory??null]);
  return result[0].wealth??reply.code(400).send({error:'Choose an as-of date through today and a horizon within the next year'});
 });
 app.post('/api/wealth',async (req,reply)=>{
  if (!req.body || typeof req.body!=='object' || Array.isArray(req.body)) {
   return reply.code(400).send({error:'Enter a wealth action and idempotency reference'});
  }
  const {ref,...payload}=req.body as Record<string,unknown>;
  const decimals=['quantity','amount','fees','taxes','target','principal','annual_rate','interest_tax',
    'term_year_fraction','penalty_rate','incurred_total','recovery_quote','interest_amount'];
  if (typeof ref!=='string'||decimals.some(key=>payload[key]!=null&&typeof payload[key]!=='string')) {
   return reply.code(400).send({error:'Use a string reference and decimal strings'});
  }
  return (await rows(`select wealth_command($1::jsonb,$2,${reportDay}) result`,[JSON.stringify(payload),ref]))[0].result;
 });
 app.get('/api/overview',async req=>{
  const {month=''}=req.query as {month?:string};
  const today=(await rows(`select (${reportDay})::text today`))[0].today;
  const selected=/^\d{4}-(0[1-9]|1[0-2])$/.test(month)?month:String(today).slice(0,7);
  const data=[selected+'-01',today];
  const [accounts,categories,budgets,summary,trend,plans,snapshots,forecast,valuations,investmentReturns,valuationHistory,categoryShare,subcategoryShare,arisanSlots,annualCaps,generatedForecast,settings,dailySpent,budgetPace,tracking,cardStatements,sourceArisan,yearSchedules,receivables,wealthReport]=await Promise.all([
   rows('select * from account_balances order by kind,name'),
   rows('select * from category_directory order by name'),
   rows(`select category,name,mode,budget::text amount,spent,accrued,safe,due_date::text as due_date,status from routine_calendar($1,$2)`,data),
   rows(`with p as (
    select $1::date ms,($1::date+interval '1 month')::date me,$2::date today,
      greatest(0,least($2::date+1,($1::date+interval '1 month')::date)-$1::date) elapsed
   ), windows as (
    select p.*,(ms-interval '1 month')::date prior_start,(ms-interval '1 year')::date yoy_start,
      least(ms,(ms-interval '1 month')::date+elapsed) prior_end,
      least((ms-interval '11 months')::date,(ms-interval '1 year')::date+elapsed) yoy_end
    from p
   )
   select coalesce(sum(a.earnings) filter(where a.on_date>=ms),0) earnings,
    coalesce(sum(a.spending) filter(where a.on_date>=ms),0) spending,
    coalesce(sum(a.spending) filter(where a.on_date>=prior_start and a.on_date<prior_end),0) prior,
    coalesce(sum(a.spending) filter(where a.on_date>=yoy_start and a.on_date<yoy_end),0) prior_year,
    count(*) filter(where a.on_date>=prior_start and a.on_date<prior_end and a.spending<>0) prior_count,
    count(*) filter(where a.on_date>=yoy_start and a.on_date<yoy_end and a.spending<>0) prior_year_count,
    max(elapsed) elapsed
   from windows w left join activity a on a.on_date>=w.yoy_start and a.on_date<w.me and a.on_date<=w.today`,data),
   rows(`select to_char(on_date,'YYYY-MM') as "month",sum(earnings) earnings,sum(spending) spending
    from activity where on_date >= $1::date-interval '11 months' and on_date<$1::date+interval '1 month' and on_date<=$2::date and (earnings<>0 or spending<>0)
    group by 1 order by 1`,data),
   rows(`select p.*,p.starts::text start_day,p.ends::text end_day,coalesce((select sum(a.spending) from activity a where a.plan=p.id and a.on_date <= $1::date),0) spent from plans p order by starts`,[today]),
   rows(`select s.*,s.on_date::text as "day",s.reported-coalesce((select sum(delta) from postings p where p.account=s.account and p.on_date<=s.on_date),0) difference from snapshots s order by s.on_date desc`),
   rows(`select *,on_date::text as "day",forecast_match_valid(settled_by,amount,on_date,$1::date) as settlement_valid from forecast_items where on_date >= $1::date and on_date < date_trunc('year',$1::date)+interval '2 years' order by on_date,id`,[today]),
   rows(`select distinct on(account) account,on_date::text as "day",value,units,verified from valuations where on_date<=$1::date order by account,on_date desc`,[today]),
   rows(`select a.id as account,coalesce(r.realized,0) realized,
    coalesce(m.investment_income,0) investment_income,coalesce(m.fees_and_taxes,0) fees_and_taxes,
    case when q.unknown=0 and (v.units is not null or q.trades>0 and not exists(
       select 1 from journals j where j.on_date<=$1::date and (j.debit=a.id or j.credit=a.id)
        and j.kind not in ('investment_buy','investment_sell'))) then coalesce(v.units,0)+coalesce(q.unit_delta,0) end units,
    (select coalesce(sum(j.amount),0) from journals j where j.kind='investment_buy' and j.debit=a.id and j.on_date<=$1::date) contributions,
    (select coalesce(sum(j.amount),0) from journals j where j.kind='investment_sell' and j.credit=a.id and j.on_date<=$1::date) withdrawals
    from accounts a left join investment_returns r on r.account=a.id left join investment_cash_returns m on m.account=a.id
    left join lateral (select on_date,units from valuations where account=a.id and on_date<=$1::date and units is not null order by on_date desc limit 1) v on true
    left join lateral (select count(*) trades,count(*) filter(where nullif(j.details->>'units','') is null) unknown,
     sum(case when j.kind='investment_buy' then 1 else -1 end*nullif(j.details->>'units','')::numeric) unit_delta
     from journals j where j.on_date>coalesce(v.on_date,date '0001-01-01') and j.on_date<=$1::date
      and (j.kind='investment_buy' and j.debit=a.id or j.kind='investment_sell' and j.credit=a.id)) q on true
    where a.kind='investment'`,[today]),
   rows(`select account,day,value,units,verified,method,unit_price,net_quote,exit_cost,available_on::text from (select v.*,on_date::text as day,
    row_number() over(partition by account order by on_date desc) ordinal from valuations v where on_date<=$1::date) h
    where ordinal<=24 order by account,day desc`,[today]),
   rows(`select coalesce(a.details->>'category_group',parent.name,c.name,'Uncategorized') name,coalesce(parent.id,c.id) category,sum(a.spending) spent
    from activity a left join categories c on c.id=a.category left join categories parent on parent.id=c.parent
    where a.on_date >= $1::date and a.on_date < $1::date+interval '1 month' and a.on_date <= $2::date and a.spending<>0
    group by 1,2 order by 3 desc,1`,data),
   rows(`select a.category,c.parent,c.name,monthly_budget_pool(a.category,a.details->>'pool') as budget_pool,sum(a.spending)::text spent
    from activity a join categories c on c.id=a.category
    where a.on_date >= $1::date and a.on_date < $1::date+interval '1 month' and a.on_date <= $2::date
     and a.plan is null and coalesce(a.details->>'scope','Monthly')='Monthly' and a.spending<>0
    group by 1,2,3,4 order by 1`,data),
   rows(`select *,payout_due::text payout_day,managed_from::text managed_day,managed_from is not null managed from arisan_slots order by account,name`),
   rows('select *,target_date::text as date from annual_cap_progress order by year desc,name'),
   rows(`select day::text as day,title,amount,optional,ref from auto_forecast($1::date,
    (date_trunc('year',$1::date)+interval '2 years'-interval '1 day')::date)`,[today]),
   rows(`select distinct on(name) name,effective::text as effective,value from owner_setting_versions where effective<=$1::date order by name,effective desc`,[today]),
   rows(`select on_date::text as day,sum(spending) amount from activity
    where on_date >= $1::date and on_date < $1::date+interval '1 month' and on_date <= $2::date
      and plan is null and coalesce(details->>'scope','Monthly')='Monthly'
      and monthly_budget_pool(category,details->>'pool') in (select category from routine_calendar($1,$2) where mode='daily') group by on_date order by on_date`,data),
   rows('select day::text as day,accrued from routine_pace($1)',[data[0]]),
   rows(`select coalesce((select min(opening_date)+1 from workbook_imports),
     (select min(on_date) from journals where kind <> 'opening'))::text starts`),
   rows(`select distinct on(account) account,as_of::text as as_of,statement_date::text as statement_date,statement_due::text as statement_due,
    statement_left,unbilled,unbilled_due::text as unbilled_due,verified
    from card_statement_estimates where as_of<=$1::date order by account,as_of desc`,[today]),
   rows('select * from source_arisan_opening'),
   rows('select * from source_year_settings order by year desc'),
   rows('select *,opened::text as opened_day,due::text as due_day from receivable_overview ro where not exists(select 1 from split_receipt_claims c join split_receipts b on b.id=c.receipt where c.claim=ro.id and b.reversal is not null) order by (outstanding=0),due nulls last,opened desc'),
   rows('select wealth_report($1,null,null) wealth',[today])
  ]);
  return {demo,today,selected,accounts,categories,budgets,summary:summary[0],trend,plans,snapshots,forecast,valuations,investmentReturns,valuationHistory,categoryShare,subcategoryShare,arisanSlots,annualCaps,generatedForecast,settings,dailySpent,budgetPace,tracking:tracking[0].starts,cardStatements,sourceArisan,yearSchedules,receivables,wealth:wealthReport[0].wealth};
 });
 app.get('/api/forecast-balance',async req=>{
  const q=req.query as {year?:string,extra?:string};
  const today=String((await rows(`select (${reportDay})::text today`))[0].today);
  const current=Number(today.slice(0,4));
  const year=Number(q.year||current);
  if(!Number.isInteger(year)||year<current||year>current+1)return {error:'Choose this year or next year'};
  return rows('select day::text as day,movement,balance,is_lowest from forecast_balance($1,$2,$3)',[today,`${year}-12-31`,q.extra==='true']);
 });
 app.get('/api/transactions',async req=>{
  const q=req.query as Record<string,string>;
  const offset=Math.max(0,Math.min(100000,Number.parseInt(q.offset||'0')||0));
  return rows(`select id,revision,on_date::text as "day",kind,note,amount,category,plan,debit,credit,spending,earnings,details,(select name from category_for_date(category,on_date)) category_name from activity
   where on_date >= coalesce(nullif($1,'')::date,'0001-01-01') and on_date <= coalesce(nullif($2,'')::date,'9999-12-31')
   and ($3='' or category=$3) and ($4='' or debit=$4 or credit=$4) and ($5='' or plan=$5)
   and ($6='' or strpos(lower(note),lower($6))>0) and kind <> 'opening' order by on_date desc,id desc limit 51 offset $7`,
   [q.from||'',q.to||'',q.category||'',q.account||'',q.plan||'',q.search||'',offset]);
 });
 app.post('/api/transactions',async req=>{
  const {ref,target,revision,...payload}=req.body as Record<string,unknown>;
  const result=await rows('select record_transaction($1::jsonb,$2,$3,$4,$5) id',[JSON.stringify(payload),'web',ref,target??null,revision??null]);
  return result[0];
 });
 app.post('/api/receivables',async req=>{
  const {ref,...body}=req.body as Record<string,unknown>;
  const result=await rows('select record_receivable($1::jsonb,$2) id',[JSON.stringify(body),ref]);
  return result[0];
 });
 app.post('/api/receivables/schedule',async req=>{
  const b=req.body as {id:string,due?:string,forecast?:boolean};
  await rows('select update_receivable($1,$2,$3)',[b.id,b.due||null,!!b.forecast]);
  return {ok:true};
 });
 app.post('/api/budgets',async req=>{
  const b=req.body as Record<string,string>;
  await rows('insert into budget_versions(category,effective,amount,mode) values($1,$2,$3,$4)',[b.category,b.effective,b.amount,b.mode]);
  return {ok:true};
 });
 app.post('/api/annual-caps',async req=>{
  const b=req.body as Record<string,string>;
  const year=Number(b.year);
  if(!Number.isInteger(year)||year<2000||year>2100||!b.category)return {error:'Enter a year and category'};
  await rows(`insert into annual_caps(year,category,amount,target_date) values($1,$2,$3,$4)
   on conflict(year,category) do update set amount=excluded.amount,target_date=excluded.target_date`,[year,b.category,b.amount,b.date||null]);
  return {ok:true};
 });
 app.post('/api/plans',async req=>{
  const b=req.body as Record<string,any>;
  await rows('insert into plans(id,name,kind,starts,ends,budget,pause_daily,icon_key) values($1,$2,$3,$4,$5,$6,$7,$8) on conflict(id) do update set name=excluded.name,starts=excluded.starts,ends=excluded.ends,budget=excluded.budget,pause_daily=excluded.pause_daily,icon_key=case when $9 then excluded.icon_key else plans.icon_key end',[b.id||randomUUID(),b.name,b.kind,b.starts,b.ends,b.budget,b.pause_daily===true,b.icon_key??null,Object.hasOwn(b,'icon_key')]);
  return {ok:true};
 });
 app.post('/api/accounts',async req=>{
  const b=req.body as Record<string,any>;
  if(b.kind==='system') return {error:'Invalid account type'};
  await rows(`insert into accounts(id,name,kind,credit_limit,statement_day,due_day,archived,icon_key,broker_for) values($1,$2,$3,$4,$5,$6,$7,$8,$9)
   on conflict(id) do update set name=excluded.name,credit_limit=excluded.credit_limit,
    statement_day=excluded.statement_day,due_day=excluded.due_day,archived=excluded.archived,icon_key=case when $10 then excluded.icon_key else accounts.icon_key end,broker_for=excluded.broker_for where accounts.kind<>'system'`,
   [b.id||randomUUID(),b.name,b.kind,b.credit_limit||null,b.statement_day||null,b.due_day||null,!!b.archived,b.icon_key??null,b.broker_for||null,Object.hasOwn(b,'icon_key')]);
  return {ok:true};
 });
 app.post('/api/openings',async req=>{
  const b=req.body as Record<string,string>;
  if (!/^-?[0-9]{1,18}(\.[0-9]{1,12})?$/.test(b.amount??'')) return {error:'Enter a signed decimal balance'};
  const negative=b.amount.startsWith('-');
  const payload={kind:'opening',date:b.date,amount:b.amount.replace(/^-/,''),...(negative?{side:'credit',from:b.account}:{to:b.account})};
  const result=await rows("select record_transaction($1::jsonb,'opening',$2) id",[JSON.stringify(payload),b.account]);
  return result[0];
 });
 app.post('/api/snapshots',async req=>{
  const b=req.body as Record<string,string>;
  await rows('insert into snapshots values($1,$2,$3,$4)',[b.account,b.date,b.amount,b.verified]);
  return {ok:true};
 });
 app.post('/api/valuations',async (req,reply)=>{
  const b=req.body as Record<string,unknown>;
  for (const key of ['value','units','net_quote','exit_cost','unit_price']) {
   if (b[key]!=null && b[key]!=='' && !/^[0-9]{1,18}(\.[0-9]{1,12})?$/.test(String(b[key]))) {
    return reply.code(400).send({error:'Use exact nonnegative decimal amounts'});
   }
  }
  const result=await rows(`insert into valuations(account,on_date,value,units,verified,method,net_quote,exit_cost,available_on,unit_price)
   select id,$2::date,$3::numeric,$4::numeric,$5::boolean,$6,$7::numeric,$8::numeric,$9::date,$13::numeric
   from accounts where id=$1 and kind='investment'
   on conflict(account,on_date) do update set value=excluded.value,units=excluded.units,verified=excluded.verified,
    method=case when $10 then excluded.method else valuations.method end,
    net_quote=case when $11 then excluded.net_quote else valuations.net_quote end,
    exit_cost=case when $11 then excluded.exit_cost else valuations.exit_cost end,
    available_on=case when $12 then excluded.available_on else valuations.available_on end,
    unit_price=case when $14 then excluded.unit_price else valuations.unit_price end returning account`,
   [b.account,b.date,b.value,b.units===''?null:b.units??null,b.verified,b.method??'market',
    b.net_quote??null,b.exit_cost??null,b.available_on??null,Object.hasOwn(b,'method'),
    Object.hasOwn(b,'net_quote')||Object.hasOwn(b,'exit_cost'),Object.hasOwn(b,'available_on'),b.unit_price??null,Object.hasOwn(b,'unit_price')]);
  return result.length?{ok:true}:reply.code(400).send({error:'Choose an investment account'});
 });
 app.post('/api/categories',async req=>{
  const b=req.body as {id?:string,name:string,parent?:string,archived?:boolean,effective?:string,icon_key?:string};
  if(!b.name?.trim()||!b.effective||b.id===b.parent&&b.id) return {error:'Enter a name, effective date and valid parent'};
  await rows('select revise_category_with_icon($1,$2,$3,$4,$5,$6)',[b.id||randomUUID(),b.parent||null,b.name,!!b.archived,b.effective,b.icon_key??null]);
  return {ok:true};
 });
 app.post('/api/year-schedules',async req=>{
  const b=req.body as Record<string,string>;
  const year=Number(b.year),payday=Number(b.payday), amount=b.salary;
  if(!Number.isInteger(year)||year<2000||year>2100||!Number.isInteger(payday)||payday<1||payday>31||
   !/^\d{1,15}(\.\d{1,6})?$/.test(amount??'')||!b.salary_category)return {error:'Enter a valid year, payday, salary, and category'};
  await rows(`insert into source_year_settings(year,salary,payday,salary_category,arisan_amount,arisan_interval,
   arisan_first_month,arisan_last_month,arisan_day,investment_monthly)
   values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) on conflict(year) do update set salary=excluded.salary,payday=excluded.payday,
   salary_category=excluded.salary_category,arisan_amount=excluded.arisan_amount,arisan_interval=excluded.arisan_interval,
   arisan_first_month=excluded.arisan_first_month,arisan_last_month=excluded.arisan_last_month,
   arisan_day=excluded.arisan_day,investment_monthly=excluded.investment_monthly`,
   [year,amount,payday,b.salary_category,b.arisan_amount||null,b.arisan_interval||null,b.arisan_first_month||null,b.arisan_last_month||null,b.arisan_day||null,b.investment_monthly||null]);
  return {ok:true};
 });
 app.post('/api/settings',async req=>{
  const b=req.body as {name:string,effective:string,value:string};
  const allowed=['Warning Threshold','Critical Threshold','Budget Limit','Emergency Reserve Months','Valuation Max Age (days)','Reconciliation Max Age (days)','Minimum Cash Floor (Rp)','Essential Monthly Expenses (Rp)'];
  if(!allowed.includes(b.name)||!/^\d{1,15}(\.\d{1,6})?$/.test(b.value??''))return {error:'Choose a supported setting and a numeric value'};
  await rows('insert into owner_setting_versions values($1,$2,$3::jsonb) on conflict(name,effective) do update set value=excluded.value',[b.name,b.effective,b.value]);
  return {ok:true};
 });
 app.post('/api/arisan-slots',async req=>{
  const b=req.body as Record<string,string>;
  const result=await rows(`insert into arisan_slots(id,account,name,payout_due,payout_right,opening_paid,opening_received)
   select $1,id,$3,$4::date,$5::numeric,$6::numeric,$7::numeric from accounts where id=$2 and kind='arisan'
   on conflict(id) do update set name=excluded.name,payout_due=excluded.payout_due,payout_right=excluded.payout_right,
    opening_paid=excluded.opening_paid,opening_received=excluded.opening_received returning id`,
   [b.id||randomUUID(),b.account,b.name,b.payout_due||null,b.payout_right||null,b.opening_paid||'0',b.opening_received||'0']);
  return result.length?{ok:true}:{error:'Choose an arisan account'};
 });
 app.get('/api/forecast-matches',async req=>{
  const q=req.query as {date?:string,amount?:string,id?:string};
  if(!q.date||!q.amount||!/^[-+]?\d+(\.\d+)?$/.test(q.amount))return [];
  return rows(`select j.id::text id,j.on_date::text as day,j.kind,j.note,
   string_agg(distinct a.name,', ' order by a.name) accounts
   from journals j join postings p on p.id=j.id join accounts a on a.id=p.account and a.kind in ('bank','cash','wallet')
   where j.on_date between $2::date-31 and $2::date+31
    and forecast_match_valid(j.id,$1::numeric,$2::date,${reportDay})
    and not exists(select 1 from forecast_items f where f.settled_by=j.id and f.id is distinct from $3::bigint)
   group by j.id order by j.on_date desc,j.id desc limit 40`,[q.amount,q.date,q.id||null]);
 });
 app.post('/api/forecast',async req=>{
  const b=req.body as Record<string,string>;
  if(b.id){
   await rows('update forecast_items set on_date=$2,title=$3,amount=$4,optional=$5,settled_by=$6,arisan_slot=$7,reserve_key=case when $10 then $8 else reserve_key end,reserve_plan=case when $11 then $9 else reserve_plan end where id=$1',[b.id,b.date,b.title,b.amount,b.optional,b.settled_by||null,b.arisan_slot||null,b.reserve_key||null,b.reserve_plan||null,Object.hasOwn(b,'reserve_key'),Object.hasOwn(b,'reserve_plan')]);
  }else{
   await rows('insert into forecast_items(on_date,title,amount,optional,settled_by,arisan_slot,reserve_key,reserve_plan) values($1,$2,$3,$4,$5,$6,$7,$8)',[b.date,b.title,b.amount,b.optional,b.settled_by||null,b.arisan_slot||null,b.reserve_key||null,b.reserve_plan||null]);
  }
  return {ok:true};
 });
 app.setErrorHandler((error,req,reply)=>{
  const e=error as Error & {code?:string};
  if(e.code==='23505') return reply.code(409).send({error:e.message});
  if(e.code?.startsWith('22')||e.code?.startsWith('23')) return reply.code(400).send({error:e.message});
  console.error("Database request failed",e.code,e.message);
  return reply.code(500).send({error:'Unable to complete the request'});
 });
 await app.register(staticFiles,{root:fileURLToPath(new URL('../dist/',import.meta.url))});
 return app;
}

if (import.meta.main) {
 const demo=process.env.MONEYBOOK_DEMO==='1';
 if(demo && process.env.DATABASE_URL) throw new Error('Demo cannot connect to a production database');
 const app=await makeApp(demo ? (process.env.MONEYBOOK_DEMO_PATH || '.demo-db-jade') : undefined);
 await app.listen({host:'0.0.0.0',port:Number(process.env.PORT||3000)});
}
