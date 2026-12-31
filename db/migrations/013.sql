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
 union all
 select r.due, sum(p.delta) from receivable_claims r join postings p on p.account=r.id and p.on_date<=p_asof
 where p_with_extra and r.forecast and r.due>p_asof and r.due<=p_end
 group by r.id,r.due having sum(p.delta)>0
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
