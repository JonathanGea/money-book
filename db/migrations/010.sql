-- Preserve the workbook's dated baseline within its published forecast horizon.
-- After new actuals arrive, build the schedule from live obligations instead.
alter function auto_forecast(date,date) rename to generated_obligations;

create function auto_forecast(p_asof date,p_end date)
returns table(day date,title text,amount numeric,optional boolean,ref text)
language sql stable set search_path=public,pg_temp as $$
with snapshot as (
 select i.digest,i.as_of from workbook_imports i
 where i.as_of=p_asof and not exists(
  select 1 from journal_audit a join journals j on j.id=a.journal_id
  where a.recorded_at>i.imported_at and j.on_date<=p_asof and j.kind<>'opening'
 )
 order by i.imported_at desc,i.digest desc limit 1
), observed as (
 select f.day,f.without_extra,lag(f.without_extra) over(order by f.day) previous
 from source_forecast_days f join snapshot s using(digest)
 where f.without_extra is not null and f.day>=s.as_of
), baseline as (
 select d.day,round(d.without_extra-d.previous,2) amount
 from observed d where d.previous is not null and d.day>p_asof and d.day<=p_end
), edge as (
 select max(day) last_day from baseline
)
select b.day,'Workbook scheduled cash flow',b.amount,false,'source-day:'||b.day
 from baseline b where b.amount<>0
union all
select a.day,a.title,a.amount,a.optional,a.ref from generated_obligations(p_asof,p_end) a
 cross join edge e where e.last_day is null or a.day>e.last_day
order by 1,5;
$$;

revoke execute on function auto_forecast(date,date),generated_obligations(date,date) from public;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=role_name) then
   execute format('revoke execute on function public.auto_forecast(date,date),public.generated_obligations(date,date) from %I',role_name);
  end if;
 end loop;
end $$;

-- Restore name resolution in the public versioned report after renaming the
-- internal function. CREATE OR REPLACE retains grants and the signature.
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
