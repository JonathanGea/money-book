-- A settlement is a specific posted cash movement, not just a journal ID.
create function forecast_match_valid(p_journal bigint,p_amount numeric,p_day date,p_asof date)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select exists (
  select 1 from journals j
  where j.id=p_journal and j.on_date<=p_asof and abs(j.on_date-p_day)<=31
   and not (j.details ? 'claim')
   and ((p_amount<0 and j.kind in ('expense','fee','tax','card_payment','arisan_contribution','investment_buy'))
     or (p_amount>0 and j.kind in ('income','dividend','interest','refund','reimbursement','investment_sell','arisan_payout')))
   and p_amount=(select sum(p.delta) from postings p join accounts a on a.id=p.account
     where p.id=j.id and a.kind in ('bank','cash','wallet'))
 );
$$;

create function forecast_match_guard() returns trigger language plpgsql set search_path=public,pg_temp as $$
begin
 if new.settled_by is not null and not forecast_match_valid(new.settled_by,new.amount,new.on_date,(now() at time zone 'Asia/Jakarta')::date) then
  raise exception using errcode='22023',message='Select a posted cash transaction of the same direction and amount within 31 days of the planned date';
 end if;
 return new;
end $$;
create trigger validate_forecast_match before insert or update of settled_by,amount,on_date on forecast_items
 for each row execute function forecast_match_guard();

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
 where not forecast_match_valid(settled_by,amount,on_date,p_asof) and on_date>p_asof and on_date<=p_end and (not optional or p_with_extra)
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
revoke execute on function forecast_match_valid(bigint,numeric,date,date),forecast_match_guard() from public;
do $$
begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function forecast_match_valid(bigint,numeric,date,date) to moneybook_app;
 end if;
end $$;
