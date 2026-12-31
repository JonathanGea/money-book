alter table source_year_settings add column if not exists salary_category text references categories;

-- Draft future obligations from actual spending and the dated plan. Individual
-- overrides stay in forecast_items. Actual cash starts with ledger postings.
create or replace function auto_forecast(p_asof date,p_end date)
returns table(day date, title text, amount numeric, optional boolean, ref text)
language sql stable set search_path=public,pg_temp as $$
with months as (
 select x::date ms,(x+interval '1 month')::date me,s.*
 from generate_series(date_trunc('month',p_asof),date_trunc('month',p_end),interval '1 month') x
 join source_year_settings s on s.year=extract(year from x)
), obligations as (
 select m.ms,m.me,f.* from months m cross join lateral routine_calendar(m.ms,p_asof) f
), cash_accounts as (
 select id from accounts where kind in ('bank','cash','wallet')
), assumed as (
 select greatest(p_asof+1,m.ms+least(m.me-m.ms,greatest(1,coalesce(m.payday,1)))-1) as day,
  'Salary' as title, greatest(0,coalesce(m.salary,0)-coalesce((select sum(a.earnings) from activity a
    where a.category=m.salary_category and a.debit in (select id from cash_accounts)
      and a.on_date>=m.ms and a.on_date<m.me and a.on_date<=p_asof),0)) amount,
  'salary:'||m.ms ref
 from months m where m.salary_category is not null
 union all
 select greatest(p_asof+1,coalesce(due_date,me-1)),name,-greatest(0,budget-spent),
  'routine:'||ms||':'||category||':'||mode from obligations where mode<>'daily'
 union all
 select z.dt,name,-(
  round(greatest(0,budget-spent)*row_number() over(partition by ms,category,mode order by z.dt)
    /count(*) over(partition by ms,category,mode),2) -
  round(greatest(0,budget-spent)*(row_number() over(partition by ms,category,mode order by z.dt)-1)
    /count(*) over(partition by ms,category,mode),2)),
  'routine-day:'||category||':'||z.dt
 from obligations cross join lateral (
  select dx::date dt from generate_series(greatest(ms,p_asof+1),me-1,interval '1 day') dx
  where not exists(select 1 from plans e where e.kind='event' and not e.source_undated and e.pause_daily and dx::date between e.starts and e.ends)
 ) z where mode='daily'
 union all
 select greatest(p_asof+1,coalesce(e.source_payment_date,e.starts)),e.name,
  -greatest(0,e.budget-coalesce((select sum(a.spending) from activity a where a.plan=e.id and a.on_date<=p_asof),0)),
  'event:'||e.id
 from plans e where e.kind='event' and e.ends>=p_asof
 union all
 select greatest(p_asof+1,coalesce(p.target_date,make_date(p.year,12,31))),p.name||' reserve',
  -greatest(0,p.amount-
    coalesce((select sum(greatest(e.budget,coalesce((select sum(a.spending) from activity a where a.plan=e.id and a.on_date<=p_asof),0)))
      from plans e where e.source_annual_category=p.category and extract(year from coalesce(e.source_payment_date,e.starts))=p.year),0)-
    coalesce((select sum(a.spending) from activity a where a.plan is null and a.details->>'scope'='Annual'
     and coalesce(a.details->>'budget_category',a.category)=p.category and extract(year from a.on_date)=p.year and a.on_date<=p_asof),0)),
  'annual:'||p.year||':'||p.category
 from annual_cap_progress p where p.year>=extract(year from p_asof)
 union all
 select greatest(p_asof+1,m.ms+least(m.me-m.ms,greatest(1,coalesce(m.arisan_day,1)))-1),
  'Arisan contribution',-greatest(0,coalesce(m.arisan_amount,0)-
   coalesce((select sum(a.amount) from activity a where a.kind='arisan_contribution' and a.credit in (select id from cash_accounts)
    and a.on_date>=m.ms and a.on_date<m.me and a.on_date<=p_asof),0)),
  'arisan:'||m.ms
 from months m where extract(month from m.ms) between coalesce(m.arisan_first_month,1) and coalesce(m.arisan_last_month,12)
  and mod(extract(month from m.ms)::int-coalesce(m.arisan_first_month,1),greatest(1,coalesce(m.arisan_interval,1)))=0
 union all
 select m.me-1,'Investment contribution',-greatest(0,coalesce(m.investment_monthly,0)-
  coalesce((select sum(a.amount) from activity a where a.kind='investment_buy' and a.credit in (select id from cash_accounts)
   and a.on_date>=m.ms and a.on_date<m.me and a.on_date<=p_asof),0)),
  'investment:'||m.ms
 from months m
 union all
 select s.payout_due,s.name||' payout right',s.payout_right,'arisan-payout:'||s.id
 from arisan_slots s where s.payout_due>p_asof and s.payout_right is not null
 union all
 select greatest(p_asof+1,date_trunc('month',p_asof)::date+a.due_day-1+
   case when extract(day from p_asof)>=a.due_day then interval '1 month' else interval '0' end)::date,
  a.name||' estimated payment',least(0,coalesce((select sum(delta) from postings where account=a.id and on_date<=p_asof),0)),
  'card:'||a.id
 from accounts a where a.kind='credit' and a.due_day is not null and exists(select 1 from workbook_imports)
)
select f.day,f.title,f.amount,false,f.ref
 from assumed f where f.day>p_asof and f.day<=p_end and f.amount<>0
 and not exists(select 1 from forecast_items o where o.source_ref=f.ref)
 order by f.day,f.ref;
$$;

create or replace function forecast_balance(p_asof date,p_end date,p_with_extra boolean)
returns table(day date,movement numeric,balance numeric,is_lowest boolean)
language sql stable set search_path=public,pg_temp as $$
with cash as (
 select coalesce(sum(p.delta),0) opening from postings p join accounts a on a.id=p.account
 where a.kind in ('bank','cash','wallet') and p.on_date<=p_asof
), flows as (
 select day,amount from auto_forecast(p_asof,p_end)
 union all
 select on_date,amount from forecast_items
 where settled_by is null and on_date>p_asof and on_date<=p_end and (not optional or p_with_extra)
 union all select p_asof,0
), daily as (
 select f.day,sum(amount) movement from flows f group by f.day
), balances as (
 select d.day,d.movement,c.opening+sum(d.movement) over(order by d.day) balance
 from daily d cross join cash c
)
select b.day,b.movement,b.balance,row_number() over(order by b.balance,b.day)=1
from balances b order by b.day;
$$;
revoke execute on function auto_forecast(date,date),forecast_balance(date,date,boolean) from public;
