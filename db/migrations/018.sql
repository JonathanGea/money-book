-- The allowance curve uses the budget calendar's existing rule and version
-- semantics. It avoids joining and aggregating the journal for every chart day.
create function routine_pace(p_month date)
returns table(day date,accrued numeric) language sql stable set search_path=pg_catalog,public,pg_temp as $$
with bounds as (
 select date_trunc('month',p_month)::date starts,(date_trunc('month',p_month)+interval '1 month')::date ends,
  (select min(opening_date)+1 from workbook_imports) tracking
), days as (
 select d::date dt,not exists(select 1 from plans e where e.kind='event' and e.pause_daily and not e.source_undated
  and d::date between e.starts and e.ends) eligible
 from bounds b cross join lateral generate_series(b.starts,b.ends-1,interval '1 day') d
), versions as (
 select distinct on(v.category) v.category,v.mode,v.amount,greatest(b.starts,v.effective) first_day,b.ends
 from budget_versions v cross join bounds b where v.effective<b.ends order by v.category,v.effective desc
), rates as (
 select coalesce(sum(r.unit_price),0) total
 from routine_rules r cross join bounds b
 where r.method='daily' and r.effective<=b.starts and (r.expires is null or r.expires>=b.starts)
  and not exists(select 1 from versions v where v.category=coalesce(nullif(r.pool_id,''),r.category))
)
select d.dt,
 (select total from rates)*(select count(*) from days k cross join bounds b
                               where k.eligible and k.dt between greatest(b.starts,b.tracking) and d.dt)
 + coalesce((select sum(round(v.amount*(select count(*) from days k where k.eligible and k.dt between v.first_day and d.dt)
    /nullif(v.ends-v.first_day,0),2)) from versions v where v.mode='daily'),0)
from days d order by d.dt;
$$;
revoke execute on function routine_pace(date) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function routine_pace(date) to moneybook_app;
 end if;
end $$;
