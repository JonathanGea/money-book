-- Imported routine budgets preserve each line and aggregate by the source pool.
create or replace function routine_calendar(p_month date,p_asof date)
returns table(category text, name text, mode text, budget numeric, spent numeric, accrued numeric, safe numeric, due_date date, status text)
language sql stable set search_path=public,pg_temp as $$
with bounds as (
 select date_trunc('month',p_month)::date starts,(date_trunc('month',p_month)+interval '1 month')::date ends,
 (select min(opening_date)+1 from workbook_imports) tracking
), days as (
 select day::date as dt, exists(
  select 1 from plans e where e.kind='event' and e.pause_daily and not e.source_undated and day::date between e.starts and e.ends
 ) covered from bounds b cross join lateral generate_series(greatest(b.starts,b.tracking),b.ends-1,interval '1 day') day
), spec as (
 select coalesce(nullif(r.pool_id,''),r.category) category,
  case when r.method='daily' then 'daily' when r.method='fixed' then 'fixed' else 'flexible' end mode,
  sum(case when r.method='daily' then r.unit_price*(select count(*) from days where not covered) else r.baseline end) budget,
  sum(case when r.method='daily' then r.unit_price*(select count(*) from days where not covered and dt<=p_asof) else 0 end) accrued,
  min(b.starts+least(b.ends-b.starts, greatest(1,coalesce(r.due_day,1)))-1) filter(where r.method='fixed') due_date
 from routine_rules r cross join bounds b
 where r.effective<=b.starts and (r.expires is null or r.expires>=b.starts)
 group by 1,2
), costs as (
 select coalesce(nullif(a.details->>'pool',''),a.category) category,sum(a.spending) amount
 from activity a cross join bounds b where a.on_date>=b.starts and a.on_date<b.ends and a.on_date<=p_asof
  and a.plan is null and coalesce(a.details->>'scope','Monthly')='Monthly'
 group by 1
), today as (select exists(select 1 from days where dt=p_asof and covered) paused)
 select s.category,coalesce(c.name,s.category),s.mode,s.budget,coalesce(x.amount,0),s.accrued,
  case when s.mode='daily' and not today.paused then greatest(0,least(s.budget,s.accrued)-coalesce(x.amount,0)) else 0 end,
  s.due_date,
  case when coalesce(x.amount,0)>s.budget then 'Over budget'
       when s.mode='fixed' and coalesce(x.amount,0)>=s.budget then 'Paid'
       when s.mode='fixed' and p_asof>=s.due_date then 'Overdue'
       when s.mode='fixed' then 'Upcoming'
       when s.mode='daily' and today.paused then 'Paused'
       when s.mode='daily' and coalesce(x.amount,0)>s.accrued then 'Over pace'
       else 'On track' end
 from spec s left join categories c on c.id=s.category left join costs x on x.category=s.category cross join today
 order by 2;
$$;

create or replace view annual_cap_progress as
 select p.year,p.category,c.name,p.amount,p.target_date,
 coalesce((select sum(e.budget) from plans e where e.kind='event' and e.source_annual_category=p.category and extract(year from coalesce(e.source_payment_date,e.starts))=p.year),0) planned_events,
 coalesce((select sum(a.spending) from activity a where a.on_date <= (now() at time zone 'Asia/Jakarta')::date and extract(year from a.on_date)=p.year
  and (a.details->>'scope'='Annual' and a.plan is null and coalesce(a.details->>'budget_category',a.category)=p.category
   or exists(select 1 from plans e where e.id=a.plan and e.source_annual_category=p.category))),0) spent
 from annual_caps p left join categories c on c.id=p.category;
revoke execute on function routine_calendar(date,date) from public;
revoke all on annual_cap_progress from public;
