-- Keep balances and cash movements in the existing journal. This migration
-- adds instrument terms, purpose metadata and links between trade and settlement.
alter table valuations add column method text not null default 'market'
 check (method in ('market','nav','buyback','contract'));
alter table valuations add column captured_journal bigint;
alter table valuations add column net_quote numeric check(net_quote>=0 and net_quote<>'NaN'::numeric);
alter table valuations add column exit_cost numeric check(exit_cost>=0 and exit_cost<>'NaN'::numeric);
alter table valuations add column available_on date;
alter table valuations add check (net_quote is null or exit_cost is null);
alter table valuations add check (exit_cost is null or exit_cost<=value);

create table wealth_instruments (
 account text primary key references accounts,
 instrument text not null check(instrument in ('broker','share','fund','gold','crypto','deposit','bond','custom')),
 quantity_mode text not null check(quantity_mode in ('units','fraction')),
 liquidity text not null check(liquidity in ('available','sale','locked','uncertain')),
 available_on date,
 settlement_days integer check(settlement_days between 0 and 366),
 check(liquidity<>'locked' or available_on is not null)
);
create table deposit_terms (
 account text primary key references wealth_instruments,
 bank text not null check(length(btrim(bank)) between 1 and 120),
 principal numeric not null check(principal>0 and principal<>'NaN'::numeric),
 opened date not null,
 maturity date not null check(maturity>opened),
 annual_rate numeric check(annual_rate between 0 and 1),
 interest_tax numeric check(interest_tax between 0 and 1),
 term_year_fraction numeric check(term_year_fraction>0 and term_year_fraction<=100),
 payout text not null check(payout in ('maturity','separate','capitalized')),
 capitalization_periods integer check(capitalization_periods between 1 and 1200),
 rollover boolean not null,
 early text not null check(early in ('allowed','prohibited','unknown')),
 penalty_rate numeric check(penalty_rate between 0 and 1),
 forfeit_interest boolean,
 check(payout<>'capitalized' or capitalization_periods is not null)
);
create table savings_goals (
 id text primary key check(length(id) between 1 and 120),
 name text not null check(length(btrim(name)) between 1 and 120),
 target numeric not null check(target>0 and target<>'NaN'::numeric),
 due date,
 emergency boolean not null default false,
 plan text unique references plans,
 archived boolean not null default false
);
create table wealth_allocations (
 id bigint generated always as identity primary key,
 goal text not null references savings_goals,
 account text not null references accounts,
 day date not null,
 delta numeric not null check(delta<>0 and delta<>'NaN'::numeric)
);
create index wealth_allocation_history on wealth_allocations(account,day,goal);
create table wealth_sales (
 trade bigint primary key references journals,
 expected_on date,
 settlement bigint unique references journals
);
create table wealth_sale_allocations (
 trade bigint references wealth_sales,
 goal text references savings_goals,
 proceeds numeric not null check(proceeds>=0),
 primary key(trade,goal)
);
create table wealth_requests (
 ref text primary key check(length(ref) between 1 and 200),
 payload jsonb not null,
 result jsonb not null
);
insert into accounts(id,name,kind) values('wealth-pending','Unsettled proceeds','system');

create or replace view postings as
 select id,on_date,case when source='wealth-trade' and kind='investment_sell' then 'wealth-pending' else debit end account,amount delta from journals union all
 select id,on_date,credit,-amount from journals union all
 select id,on_date,credit,amount-(details->>'cost_basis')::numeric
 from journals where kind='investment_sell' and details ? 'cost_basis' union all
 select id,on_date,'capital',(details->>'cost_basis')::numeric-amount
 from journals where kind='investment_sell' and details ? 'cost_basis' union all
 select id,on_date,details->>'claim',(details->>'recoverable')::numeric
 from journals where kind='expense' and source='receivables' and details->>'action'='split' union all
 select id,on_date,'expense',-(details->>'recoverable')::numeric
 from journals where kind='expense' and source='receivables' and details->>'action'='split' union all
 select j.id,j.on_date,r.claim,case when j.id=b.journal then c.original else -c.original end
 from split_receipts b join split_receipt_claims r on r.receipt=b.id
 join receivable_claims c on c.id=r.claim join journals j on j.id in (b.journal,b.reversal) union all
 select j.id,j.on_date,'expense',case when j.id=b.journal then -(j.details->>'recoverable')::numeric else (j.details->>'recoverable')::numeric end
 from split_receipts b join journals j on j.id in (b.journal,b.reversal);

create function wealth_decimal(v text) returns numeric
language plpgsql immutable set search_path=pg_catalog,public,pg_temp as $$
begin
 if v is not null and v !~ '^[0-9]{1,18}(\.[0-9]{1,12})?$' then
  raise exception using errcode='22023',message='Use an exact nonnegative decimal string';
 end if;
 return v::numeric;
end $$;

-- A complete quantity requires a dated baseline or complete opening trades.
-- A fractional position opens as an explicitly declared whole stake.
create function wealth_quantity(p_account text,p_day date) returns numeric
language sql stable set search_path=pg_catalog,public,pg_temp as $$
with mode as (
 select coalesce((select quantity_mode from wealth_instruments where account=p_account),'units') kind
), anchor as (
 select v.on_date,v.captured_journal,v.units from valuations v,mode m
 where v.account=p_account and v.on_date<=p_day and v.units is not null and m.kind='units'
 order by v.on_date desc limit 1
), movements as (
 select j.*,case when j.kind='investment_buy' and j.debit=p_account then 1
                 when j.kind='investment_sell' and j.credit=p_account then -1 end direction,
        nullif(j.details->>case when m.kind='fraction' then 'fraction' else 'units' end,'')::numeric quantity
 from journals j cross join mode m
 where (j.debit=p_account or j.credit=p_account) and j.on_date<=p_day
 and not (j.kind='interest' and j.source='wealth-interest')
 and (not exists(select 1 from anchor) or exists(select 1 from anchor a
      where (j.on_date,j.id)>(a.on_date,coalesce(a.captured_journal,9223372036854775807))))
)
select case when count(*) filter(where direction is null or quantity is null)>0 then null
 when count(*)>0 or exists(select 1 from anchor)
 then coalesce((select units from anchor),0)+coalesce(sum(direction*quantity),0) end
from movements;
$$;

create function wealth_allocated(p_account text,p_day date)
returns table(goal text,quantity numeric)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select x.goal,sum(delta) from wealth_allocations x
 where account=p_account and day<=p_day group by x.goal having sum(delta)<>0
$$;

create function wealth_capacity(p_account text,p_day date) returns numeric
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select case when kind='investment' then wealth_quantity(id,p_day)
             when kind in ('cash','bank','wallet') then
              (select coalesce(sum(delta),0) from postings p where p.account=accounts.id and p.on_date<=p_day)
        end from accounts where id=p_account
$$;

create function wealth_check_allocations(p_account text,p_from date) returns void
language plpgsql set search_path=pg_catalog,public,pg_temp as $$
begin
 if not exists(select 1 from wealth_allocations where account=p_account) then return; end if;
 if exists(
  select 1 from (
   select p_from as day union select x.day from wealth_allocations x where account=p_account and x.day>=p_from
   union select on_date from postings where account=p_account and on_date>=p_from
  ) d cross join lateral (
    select sum(quantity) total,min(quantity) smallest from wealth_allocated(p_account,d.day)
  ) a
  where a.smallest<0 or a.total>0 and (wealth_capacity(p_account,d.day) is null or a.total>wealth_capacity(p_account,d.day))
 ) then raise exception using errcode='22023',message='Movement exceeds unallocated balance or would invalidate a goal allocation';end if;
end $$;

-- Serialize all mutations that can affect capacity. Existing journal callers use
-- the same invariant, including corrections, splits, refunds and imports.
create function wealth_before_journal() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 perform pg_advisory_xact_lock(184381792);
 if tg_op<>'INSERT' then
  if old.source like 'wealth-%' or old.details ? 'goal' then
   raise exception using errcode='22023',message='Goal and managed wealth journals are immutable';
  end if;
  if tg_op='DELETE' then return old;end if;
 end if;
 if new.source not like 'wealth-%' and (new.details ? 'goal' or new.details ? 'fraction' or new.details ? 'slot' or new.debit in ('wealth-pending','wealth-loss') or new.credit in ('wealth-pending','wealth-loss')
  or exists(select 1 from wealth_instruments i join accounts a on a.id=i.account
     where a.kind='investment' and a.id in (new.debit,new.credit) and new.kind not in ('dividend','interest'))) then
  raise exception using errcode='22023',message='Use the managed wealth workflow for this movement';
 end if;
 return new;
end $$;
create trigger a_wealth_before_journal before insert or update or delete on journals
 for each row execute function wealth_before_journal();

create function wealth_after_journal() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare ids text[];
declare asset text;
declare since date;
begin
 if tg_op='DELETE' then ids=array[old.debit,old.credit];since=old.on_date;
 else
  ids=array[new.debit,new.credit];since=new.on_date;
  if tg_op='UPDATE' then ids=ids||array[old.debit,old.credit];since=least(since,old.on_date);end if;
 end if;
 for asset in select distinct unnest(ids) loop
  perform wealth_check_allocations(asset,since);
 end loop;
 return null;
end $$;
create trigger wealth_after_journal after insert or update or delete on journals
 for each row execute function wealth_after_journal();

create function wealth_mark() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare available numeric;
begin
 perform pg_advisory_xact_lock(184381792);
 if new.value='NaN'::numeric or new.units='NaN'::numeric or new.units=0 and new.value<>0 then
  raise exception using errcode='22023',message='Invalid valuation quantity or value';
 end if;
 select max(id) into new.captured_journal from journals
 where on_date=new.on_date and (debit=new.account or credit=new.account);
 new.captured_journal=coalesce(new.captured_journal,0);
 if new.available_on<new.on_date then
  raise exception using errcode='22023',message='Quote availability cannot precede its observation';
 end if;
 -- A mark is an observation, including for legacy positions with unknown units.
 -- Known managed holdings cannot silently replace their trade quantities.
 if new.units is not null and exists(select 1 from wealth_instruments where account=new.account) then
  available=wealth_quantity(new.account,new.on_date);
  if exists(select 1 from wealth_instruments where account=new.account and quantity_mode='fraction')
    or available is not null and available<>new.units then
   raise exception using errcode='22023',message='Valuation units must agree with the recorded holding';
  end if;
 end if;
 return new;
end $$;
create trigger wealth_mark before insert or update on valuations for each row execute function wealth_mark();

insert into accounts(id,name,kind) values('wealth-loss','Claim write-offs','system');
alter table arisan_slots add column managed_from date;
alter table arisan_slots add column incurred_total numeric check(incurred_total>=0 and incurred_total<>'NaN'::numeric);
alter table arisan_slots add column recovery_quote numeric check(recovery_quote>=0 and recovery_quote<>'NaN'::numeric);
alter table forecast_items add column reserve_key text;
alter table forecast_items add column reserve_plan text references plans;
create unique index forecast_reserve_key on forecast_items(reserve_key) where reserve_key is not null;

create function wealth_circle_opening_guard() returns trigger
language plpgsql set search_path=pg_catalog,public,pg_temp as $$
begin
 if old.managed_from is not null and
  (new.account,new.opening_paid,new.opening_received,new.managed_from) is distinct from
  (old.account,old.opening_paid,old.opening_received,old.managed_from) then
  raise exception using errcode='22023',message='Managed slot opening and start date are immutable';
 end if;
 return new;
end $$;
create trigger wealth_circle_opening_guard before update on arisan_slots
 for each row execute function wealth_circle_opening_guard();

create function wealth_circle(p_asof date)
returns table(id text,account text,name text,due date,paid numeric,received numeric,
 written_off numeric,expected_payout numeric,claim numeric,obligation numeric,recovery numeric,legacy_offset numeric)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with slot as (
  select s.*,s.opening_paid+coalesce(m.paid,0) paid,
   s.opening_received+coalesce(m.received,0) received,coalesce(m.loss,0) loss
  from arisan_slots s left join lateral (
   select sum(amount) filter(where kind='arisan_contribution') paid,
    sum(amount) filter(where kind='arisan_payout') received,
    sum(amount) filter(where kind='arisan_write_off') loss
   from journals j where j.source='wealth-circle' and j.details->>'slot'=s.id and j.on_date<=p_asof
  ) m on true
  where s.managed_from<=p_asof
 )
 select id,account,name,payout_due,paid,received,loss,payout_right,
   greatest(0,coalesce(payout_right,paid)-received-loss),
   case when incurred_total is not null then greatest(0,incurred_total-paid) end,
   case when recovery_quote is not null then least(recovery_quote,greatest(0,coalesce(payout_right,paid)-received-loss)) end,
   paid-received-loss
 from slot;
$$;

create function wealth_command(p jsonb,p_ref text,p_today date) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare action text:=p->>'action';
declare asset text:=p->>'account';
declare cash text:=p->>'cash';
declare purpose text:=p->>'goal';
declare day date:=nullif(p->>'date','')::date;
declare credited_interest numeric:=wealth_decimal(p->>'interest_amount');
declare q numeric:=wealth_decimal(p->>'quantity');
declare amount numeric:=wealth_decimal(p->>'amount');
declare fees numeric:=wealth_decimal(p->>'fees');
declare taxes numeric:=wealth_decimal(p->>'taxes');
declare result jsonb;
declare old_request wealth_requests;
declare inst wealth_instruments;
declare goal savings_goals;
declare trade journals;
declare sale wealth_sales;
declare circle record;
declare item record;
declare j bigint;
declare interest_journal bigint;
declare total numeric;
declare basis numeric;
declare part numeric;
declare allocation_start bigint;
declare payload jsonb;
declare expected date:=nullif(p->>'expected_on','')::date;
declare cash_kind text;
declare asset_kind text;
declare mode_key text;
begin
 if length(coalesce(p_ref,'')) not between 1 and 200 then
  raise exception using errcode='22023',message='An idempotency reference is required';
 end if;
 perform pg_advisory_xact_lock(184381792);
 select * into old_request from wealth_requests where ref=p_ref;
 if found then
  if old_request.payload<>p then raise exception using errcode='23505',message='Reference already used with a different payload';end if;
  return old_request.result;
 end if;
 if day>p_today then raise exception using errcode='22023',message='Actual movements cannot be future dated';end if;

 select kind into cash_kind from accounts where id=cash and not archived;
 select kind into asset_kind from accounts where id=asset and not archived;
 select * into inst from wealth_instruments where account=asset;
 select * into goal from savings_goals where id=purpose;
 result=jsonb_build_object('ok',true);

 case action
 when 'instrument' then
  if asset_kind is distinct from 'investment' or inst.quantity_mode is not null and inst.quantity_mode is distinct from p->>'quantity_mode' then
   raise exception using errcode='22023',message='Choose a holding and preserve its recorded quantity mode';
  end if;
  insert into wealth_instruments values(asset,p->>'instrument',p->>'quantity_mode',p->>'liquidity',
    nullif(p->>'available_on','')::date,nullif(p->>'settlement_days','')::integer)
  on conflict(account) do update set instrument=excluded.instrument,liquidity=excluded.liquidity,
    available_on=excluded.available_on,settlement_days=excluded.settlement_days;
  if exists(select 1 from deposit_terms where account=asset) and p->>'instrument'<>'deposit' then
   raise exception using errcode='22023',message='A configured deposit must retain its instrument type';
  end if;
 when 'goal' then
  if purpose is null or nullif(p->>'plan','') is not null and not exists(select 1 from plans where id=p->>'plan') then
   raise exception using errcode='22023',message='Choose a goal ID and an existing plan if linked';
  end if;
  insert into savings_goals values(purpose,p->>'name',wealth_decimal(p->>'target'),
   nullif(p->>'due','')::date,coalesce((p->>'emergency')::boolean,false),nullif(p->>'plan',''),
   coalesce((p->>'archived')::boolean,false))
  on conflict(id) do update set name=excluded.name,target=excluded.target,due=excluded.due,emergency=excluded.emergency,
   plan=excluded.plan,archived=excluded.archived;
 when 'allocation' then
  if day is null or goal.id is null or coalesce(asset_kind,'') not in ('investment','bank','cash','wallet')
     or q is null or coalesce(p->>'direction','') not in ('reserve','release')
     or q<=0 or goal.archived and p->>'direction'='reserve' then
   raise exception using errcode='22023',message='Enter a valid purpose, date and positive allocation';
  end if;
  insert into wealth_allocations(goal,account,day,delta)
   values(purpose,asset,day,case when p->>'direction'='release' then -q else q end);
  perform wealth_check_allocations(asset,day);
 when 'goal_cash' then
  if day is null or goal.id is null or coalesce(cash_kind,'') not in ('bank','cash','wallet')
   or amount is null or amount<=0 or coalesce(p->>'kind','') not in ('transfer','expense','refund') then
   raise exception using errcode='22023',message='Choose a goal, cash account and valid movement';
  end if;
  if p->>'kind'='transfer' and not exists(select 1 from accounts where id=asset and not archived and kind in ('bank','cash','wallet')) then
   raise exception using errcode='22023',message='Choose a cash destination';
  end if;
  insert into wealth_allocations(goal,account,day,delta) values(purpose,cash,day,
   case when p->>'kind'='refund' then amount else -amount end);
  if p->>'kind'='transfer' then
   insert into wealth_allocations(goal,account,day,delta) values(purpose,asset,day,amount);
  end if;
  payload=jsonb_build_object('kind',p->>'kind','date',day,'amount',amount::text,'goal',purpose,
   'from',case when p->>'kind'<>'refund' then cash end,
   'to',case when p->>'kind'='refund' then cash when p->>'kind'='transfer' then asset end,
   'category',p->>'category','plan',case when p->>'kind'<>'transfer' then goal.plan end,'note',p->>'note');
  j=record_transaction(payload,'wealth-goal',p_ref);
 when 'buy','sell' then
  if day is null or inst.account is null or coalesce(cash_kind,'') not in ('bank','cash','wallet')
   or q is null or q<=0 or amount is null or amount<=0
   or exists(select 1 from journals where on_date>day and (credit=asset or debit=asset))
   or exists(select 1 from valuations where account=asset and on_date>day and units is not null) then
   raise exception using errcode='22023',message='Enter quantity, actual net cash and dates for the managed holding';
  end if;
  mode_key=case when inst.quantity_mode='units' then 'units' else 'fraction' end;
  total=wealth_quantity(asset,day);
  if total<0 or inst.quantity_mode='fraction' and action='buy' and (coalesce(total,0)+q>1 or total is null and q<>1)
    or total is null and exists(select 1 from postings where account=asset and on_date<=day) then
   raise exception using errcode='22023',message='Establish a valid quantity before recording a trade';
  end if;
  payload=jsonb_build_object('kind',case when action='buy' then 'investment_buy' else 'investment_sell' end,
   'date',day,'from',case when action='buy' then cash else asset end,'to',case when action='buy' then asset else cash end,
   'amount',amount::text,mode_key,q::text,'fees',fees::text,'taxes',taxes::text,'note',p->>'note');
  if action='buy' then
   if purpose is not null then
    if goal.id is null or goal.archived then raise exception using errcode='22023',message='Choose an active goal';end if;
    part=least(amount,coalesce((select quantity from wealth_allocated(cash,day) a where a.goal=purpose),0));
    if part>0 then
     insert into wealth_allocations(goal,account,day,delta) values(purpose,cash,day,-part);
    end if;
    insert into wealth_allocations(goal,account,day,delta) values(purpose,asset,day,q);
   end if;
   j=record_transaction(payload,'wealth-trade',p_ref);
  else
   if total is null or q>total or expected<day then
    raise exception using errcode='22023',message='Sale quantity or expected settlement date is invalid';
   end if;
   if inst.instrument='deposit' then
    if not exists(select 1 from deposit_terms where account=asset and day>=opened and (day>=maturity or early='allowed')) then
     raise exception using errcode='22023',message='Deposit redemption requires applicable, verified terms';
    end if;
   end if;
   select coalesce(sum(delta),0) into basis from postings where account=asset and on_date<=day;
   basis=case when q=total then basis else round(basis*q/total,12) end;
   select coalesce(max(id),0) into allocation_start from wealth_allocations;
   -- Quantize group boundaries so General receives the exact remainder.
   for item in select a.*,sum(quantity) over(order by a.goal) running
    from wealth_allocated(asset,day) a order by a.goal loop
    part=round(item.running*q/total,12)-round((item.running-item.quantity)*q/total,12);
    if part>0 then
     insert into wealth_allocations(goal,account,day,delta) values(item.goal,asset,day,-part);
    end if;
   end loop;
   j=record_transaction(payload||jsonb_build_object('cost_basis',basis::text),'wealth-trade',p_ref);
   insert into wealth_sales(trade,expected_on) values(j,coalesce(expected,day+inst.settlement_days));
   insert into wealth_sale_allocations(trade,goal,proceeds)
   select j,x.goal,round(amount*x.running/q,12)-round(amount*(x.running+x.delta)/q,12)
   from (
    select a.goal,a.delta,sum(-a.delta) over(order by a.goal) running from wealth_allocations a
    where a.account=asset and a.id>allocation_start
   ) x;
  end if;
 when 'settlement_schedule' then
  update wealth_sales as s set expected_on=expected
   from journals as t where s.trade=t.id and s.trade=(p->>'trade')::bigint and s.settlement is null
   and (expected is null or expected>=t.on_date);
  if not found then raise exception using errcode='22023',message='Choose an unsettled trade and a valid expected date';end if;
 when 'settle' then
  select * into sale from wealth_sales where wealth_sales.trade=(p->>'trade')::bigint;
  select * into trade from journals where id=sale.trade;
  if trade.id is null or day is null or day<trade.on_date or sale.settlement is not null then
   raise exception using errcode='22023',message='Choose an unsettled trade and valid settlement date';
  end if;
  j=record_transaction(jsonb_build_object('kind','transfer','date',day,'amount',trade.amount::text,
    'from','wealth-pending','to',trade.debit,'trade',trade.id::text),'wealth-settlement',p_ref);
  if credited_interest>0 then
   if not exists(select 1 from deposit_terms where account=trade.credit) then
    raise exception using errcode='22023',message='Separate settlement interest applies to deposits';
   end if;
   interest_journal=record_transaction(jsonb_build_object('kind','interest','date',day,'amount',credited_interest::text,
      'to',trade.debit,'asset_account',trade.credit,'fees',p->>'fees','taxes',p->>'taxes'),'wealth-interest',p_ref);
   result=result||jsonb_build_object('interestJournal',interest_journal::text);
  end if;
  update wealth_sales set settlement=j where wealth_sales.trade=trade.id;
  insert into wealth_allocations(goal,account,day,delta)
   select a.goal,trade.debit,day,a.proceeds+
    round(coalesce(credited_interest,0)*a.running/trade.amount,12)-
    round(coalesce(credited_interest,0)*(a.running-a.proceeds)/trade.amount,12)
   from (select x.*,sum(x.proceeds) over(order by x.goal) running from wealth_sale_allocations x where x.trade=trade.id) a
   where a.proceeds>0;
  perform wealth_check_allocations(trade.debit,day);
 when 'deposit_interest' then
  if day is null or amount is null or amount<=0 or not exists(select 1 from deposit_terms d
      where d.account=asset and d.opened<=day and (p->>'payout'='cash' or p->>'payout'='capitalize' and d.payout='capitalized'))
   or p->>'payout'='cash' and coalesce(cash_kind,'') not in ('bank','cash','wallet') then
   raise exception using errcode='22023',message='Choose a deposit and valid interest credit';
  end if;
  j=record_transaction(jsonb_build_object('kind','interest','date',day,'amount',amount::text,'asset_account',asset,
    'to',case when p->>'payout'='capitalize' then asset else cash end,'fees',fees::text,'taxes',taxes::text),'wealth-interest',p_ref);
  if p->>'payout'='cash' and purpose is not null then
   if goal.id is null or goal.archived then raise exception using errcode='22023',message='Choose an active goal';end if;
   insert into wealth_allocations(goal,account,day,delta) values(purpose,cash,day,amount);
   perform wealth_check_allocations(cash,day);
  end if;
 when 'deposit' then
  if inst.instrument is distinct from 'deposit' or inst.quantity_mode<>'fraction' then raise exception using errcode='22023',message='Configure a deposit instrument first';end if;
  insert into deposit_terms values(asset,p->>'bank',wealth_decimal(p->>'principal'),(p->>'opened')::date,(p->>'maturity')::date,
   wealth_decimal(p->>'annual_rate'),wealth_decimal(p->>'interest_tax'),wealth_decimal(p->>'term_year_fraction'),
   p->>'payout',(p->>'capitalization_periods')::integer,(p->>'rollover')::boolean,p->>'early',
   wealth_decimal(p->>'penalty_rate'),(p->>'forfeit_interest')::boolean)
  on conflict(account) do update set bank=excluded.bank,principal=excluded.principal,opened=excluded.opened,
   maturity=excluded.maturity,annual_rate=excluded.annual_rate,interest_tax=excluded.interest_tax,
   term_year_fraction=excluded.term_year_fraction,payout=excluded.payout,capitalization_periods=excluded.capitalization_periods,
   rollover=excluded.rollover,early=excluded.early,penalty_rate=excluded.penalty_rate,forfeit_interest=excluded.forfeit_interest;
 when 'circle_terms' then
  update arisan_slots as s set managed_from=coalesce(s.managed_from,day),incurred_total=wealth_decimal(p->>'incurred_total'),
   recovery_quote=wealth_decimal(p->>'recovery_quote')
   where s.id=p->>'slot' and day is not null and (s.managed_from is null or s.managed_from=day);
  if not found then raise exception using errcode='22023',message='Choose a slot and the original managed start date';end if;
 when 'circle_contribute','circle_payout','circle_write_off' then
  select * into circle from wealth_circle(day) where id=p->>'slot';
  if circle.id is null or amount is null or amount<=0 or action<>'circle_write_off' and coalesce(cash_kind,'') not in ('bank','cash','wallet')
    or action<>'circle_contribute' and amount>circle.claim
    or exists(select 1 from journals where source='wealth-circle' and details->>'slot'=circle.id and on_date>day) then
   raise exception using errcode='22023',message='Choose an active circle slot, a valid amount and cash account';
  end if;
  payload=jsonb_build_object('date',day,'amount',amount::text,'slot',circle.id,'note',p->>'note');
  if action='circle_write_off' then
   insert into journals(source,external_ref,original,details,on_date,kind,debit,credit,amount)
    values('wealth-circle',p_ref,p,payload,day,'arisan_write_off','wealth-loss',circle.account,amount) returning id into j;
   insert into journal_audit(journal_id,revision,actor,payload) values(j,1,'wealth-circle',p);
  else
   payload=payload||case when action='circle_contribute' then
    jsonb_build_object('kind','arisan_contribution','from',cash,'to',circle.account) else
    jsonb_build_object('kind','arisan_payout','from',circle.account,'to',cash) end;
   j=record_transaction(payload,'wealth-circle',p_ref);
  end if;
 else raise exception using errcode='22023',message='Unsupported wealth action';
 end case;

 if j is not null then result=result||jsonb_build_object('journal',j::text);end if;
 insert into wealth_requests values(p_ref,p,result);
 return result;
end $$;

create function wealth_deposits(p_asof date)
returns table(account text, principal numeric, maturity date, projected_interest numeric, projected_payout numeric,
  redemption numeric, redemption_day date, status text)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with terms as (
  select d.*,wealth_quantity(d.account,p_asof) fraction,
   case when payout='capitalized' then round(principal*(power(1+annual_rate*term_year_fraction*(1-interest_tax)
          /capitalization_periods,capitalization_periods)-1),12)
    else round(principal*annual_rate*term_year_fraction*(1-interest_tax),12) end net_interest,
   coalesce((select sum(j.amount) from journals j where j.kind='interest' and j.details->>'asset_account'=d.account
    and j.on_date between d.opened and p_asof),0) net_credited,
   coalesce((select sum(j.amount) from journals j where j.kind='interest' and j.source='wealth-interest'
    and j.debit=d.account and j.on_date between d.opened and p_asof),0) capitalized
  from deposit_terms d where d.opened<=p_asof
 )
 select t.account,(t.principal+t.capitalized)*t.fraction,t.maturity,t.net_interest*t.fraction,
  case when t.rollover then null
   when t.payout='separate' then t.principal*t.fraction
   when t.net_interest is not null then (t.principal+t.capitalized)*t.fraction+greatest(0,t.net_interest*t.fraction-t.net_credited) end,
  case when p_asof<t.maturity and t.early='allowed' and t.forfeit_interest and t.penalty_rate is not null
   then round(t.principal*t.fraction*(1-t.penalty_rate),12) end,
  case when p_asof<t.maturity and t.early='allowed' and t.forfeit_interest and t.penalty_rate is not null then p_asof end,
  case when t.fraction=0 then 'redeemed' when p_asof>=t.maturity then 'verify_maturity'
   when t.rollover then 'rollover' when t.early='prohibited' then 'early_prohibited'
   when t.early='unknown' or t.penalty_rate is null or t.forfeit_interest is distinct from true then 'early_quote_required'
   else 'early_estimable' end
 from terms t;
$$;

create function wealth_holdings(p_asof date)
returns table(account text,name text,instrument text,quantity_mode text,quantity numeric,remaining_basis numeric,average_cost numeric,
 current_value numeric,valuation_on date,valuation_method text,valuation_status text,latest_observation numeric,
 liquidation_value numeric,liquidity text,available_on date,
 unrealized numeric,unrealized_pct numeric,realized numeric,net_dividend numeric,net_interest numeric,
 settled_proceeds numeric,unsettled_proceeds numeric,fees_and_taxes numeric)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with config as (
  select (select value::text::numeric from owner_setting_versions
    where name='Valuation Max Age (days)' and effective<=p_asof order by effective desc limit 1) max_age
 ), details as (
  select a.id,a.name,coalesce(i.instrument,'custom') instrument,coalesce(i.quantity_mode,'units') quantity_mode,
   wealth_quantity(a.id,p_asof) q, coalesce(b.basis,0) basis,
   coalesce(i.liquidity,'sale') liquidity,i.available_on,i.settlement_days,
   v.on_date,v.value,v.method,v.net_quote,v.exit_cost,v.available_on quote_available,d.principal contract_principal,
   d.redemption,d.redemption_day,d.status deposit_status,
   case
    when coalesce(b.basis,0)=0 and (b.touched is null and v.on_date is null or wealth_quantity(a.id,p_asof)=0) then 'closed'
    when v.on_date is null and d.principal is not null and d.status<>'verify_maturity' then 'contract'
    when v.on_date is null and exists(select 1 from valuations f where f.account=a.id and f.on_date>p_asof) then 'future_only'
    when v.on_date is null then 'missing'
    when v.value='NaN'::numeric or v.units='NaN'::numeric or v.units=0 and v.value<>0
      or wealth_quantity(a.id,p_asof)<0 then 'invalid'
    when exists(select 1 from journals j where j.on_date<=p_asof and (j.debit=a.id or j.credit=a.id)
       and (j.kind in ('opening','investment_buy','investment_sell','transfer') or j.kind='interest' and j.debit=a.id)
       and (j.on_date,j.id)>(v.on_date,coalesce(v.captured_journal,9223372036854775807))) then 'post_trade'
    when v.captured_journal is null and exists(select 1 from journals j where j.on_date=v.on_date
     and (j.debit=a.id or j.credit=a.id) and j.kind in ('investment_buy','investment_sell')) then 'ambiguous_same_day'
    when not v.verified then 'unverified'
    when p_asof>v.on_date and c.max_age is null then 'age_policy_unknown'
    when p_asof-v.on_date>c.max_age then 'stale'
    else 'current' end state,
    r.realized,r.net_dividend,r.net_interest,r.settled,r.pending,r.charges
  from accounts a cross join config c left join wealth_instruments i on i.account=a.id
  left join wealth_deposits(p_asof) d on d.account=a.id and d.status<>'redeemed'
  left join lateral (select sum(delta) basis,max(p.on_date) touched from postings p where p.account=a.id and p.on_date<=p_asof) b on true
  left join lateral (select * from valuations v where v.account=a.id and v.on_date<=p_asof order by on_date desc limit 1) v on true
  left join lateral (
   select coalesce(sum(j.amount-(j.details->>'cost_basis')::numeric) filter(where j.kind='investment_sell'),0) realized,
    coalesce(sum(j.amount) filter(where j.kind='dividend'),0) net_dividend,
    coalesce(sum(j.amount) filter(where j.kind='interest'),0) net_interest,
    coalesce(sum(j.amount) filter(where j.kind='investment_sell' and (s.trade is null or st.on_date<=p_asof)),0) settled,
    coalesce(sum(j.amount) filter(where j.kind='investment_sell' and s.trade is not null and (st.on_date is null or st.on_date>p_asof)),0) pending,
    coalesce(sum(coalesce(nullif(j.details->>'fees','')::numeric,0)+coalesce(nullif(j.details->>'taxes','')::numeric,0)),0) charges
   from journals j left join wealth_sales s on s.trade=j.id left join journals st on st.id=s.settlement
   where j.on_date<=p_asof and (j.kind='investment_sell' and j.credit=a.id or j.kind='investment_buy' and j.debit=a.id
    or j.kind in ('dividend','interest') and j.details->>'asset_account'=a.id)
  ) r on true
  where a.kind='investment'
 ), valued as (
  select *,case state when 'current' then value when 'closed' then 0 when 'contract' then contract_principal end gross,
   case when state='closed' then 0 when state='current' and net_quote is not null then net_quote
    when state='current' and exit_cost is not null then value-exit_cost
    when instrument='deposit' and state in ('current','contract') then redemption end net,
   case when state='closed' then null
    when state='current' and (net_quote is not null or exit_cost is not null)
     then coalesce(quote_available,case when liquidity='available' then p_asof
      when liquidity='sale' then p_asof+settlement_days
      when liquidity='locked' then greatest(p_asof,available_on) end)
    when instrument='deposit' and state in ('current','contract') then redemption_day end net_day
   from details
 )
 select id,name,instrument,quantity_mode,q,basis,case when q>0 then round(basis/q,12) end,gross,on_date,
  case when state='contract' then 'contract' else method end,state,value,net,liquidity,net_day,
  gross-basis,case when basis>0 then round((gross-basis)*100/basis,6) end,
  realized,net_dividend,net_interest,settled,pending,charges
 from valued;
$$;

create function wealth_parts(p_asof date)
returns table(account text,goal text,quantity numeric,cost numeric,gross numeric,net numeric,available_on date,liquidity text)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with holdings as (select * from wealth_holdings(p_asof)),
 cash as (
  select a.id,coalesce(sum(p.delta),0) amount from accounts a
  left join postings p on p.account=a.id and p.on_date<=p_asof
  where a.kind in ('cash','bank','wallet') group by a.id
 ), slices as (
  select h.*,a.goal,a.quantity allocated_quantity,
   sum(a.quantity) over(partition by h.account order by a.goal) running
  from holdings h cross join lateral wealth_allocated(h.account,p_asof) a
 ), allocated_investments as (
  select s.account,s.goal,s.allocated_quantity as quantity,
   round(s.remaining_basis*s.running/nullif(s.quantity,0),12)-round(s.remaining_basis*(s.running-s.allocated_quantity)/nullif(s.quantity,0),12) cost,
   round(s.current_value*s.running/nullif(s.quantity,0),12)-round(s.current_value*(s.running-s.allocated_quantity)/nullif(s.quantity,0),12) gross,
   round(s.liquidation_value*s.running/nullif(s.quantity,0),12)-round(s.liquidation_value*(s.running-s.allocated_quantity)/nullif(s.quantity,0),12) net,
   s.available_on,
   case when s.liquidity='available' then 'sale' else s.liquidity end liquidity
  from slices s
 ), allocated_cash as (
  select c.id account,a.goal,a.quantity from cash c cross join lateral wealth_allocated(c.id,p_asof) a
 ), pending as (
  select j.id,j.credit account,j.amount,case when s.expected_on>=p_asof then s.expected_on end expected_on
  from wealth_sales s join journals j on j.id=s.trade left join journals st on st.id=s.settlement
  where j.on_date<=p_asof and (st.on_date is null or st.on_date>p_asof)
 )
 select * from allocated_investments
 union all
 select h.account,null,h.quantity-coalesce(a.quantity,0),h.remaining_basis-coalesce(a.cost,0),
  h.current_value-coalesce(a.gross,0),h.liquidation_value-coalesce(a.net,0),h.available_on,case when h.liquidity='available' then 'sale' else h.liquidity end
 from holdings h left join lateral (
  select sum(i.quantity) quantity,sum(i.cost) cost,sum(i.gross) gross,sum(i.net) net
  from allocated_investments i where i.account=h.account
 ) a on true
 where (h.quantity is null or h.quantity<>coalesce(a.quantity,0) or h.valuation_status<>'closed' and a.quantity is null)
 union all
 select c.id,null,c.amount-coalesce((select sum(a.quantity) from allocated_cash a where a.account=c.id),0),
  c.amount-coalesce((select sum(a.quantity) from allocated_cash a where a.account=c.id),0),
  c.amount-coalesce((select sum(a.quantity) from allocated_cash a where a.account=c.id),0),
  c.amount-coalesce((select sum(a.quantity) from allocated_cash a where a.account=c.id),0),p_asof,'available'
 from cash c
 union all
 select a.account,a.goal,a.quantity,a.quantity,a.quantity,a.quantity,p_asof,'available' from allocated_cash a
 union all
 select p.account,a.goal,null,a.proceeds,a.proceeds,a.proceeds,p.expected_on,'settlement'
 from pending p join wealth_sale_allocations a on a.trade=p.id where a.proceeds>0
 union all
 select p.account,null,null,rest.value,rest.value,rest.value,p.expected_on,'settlement'
 from pending p cross join lateral (
  select p.amount-coalesce(sum(a.proceeds),0) value from wealth_sale_allocations a where a.trade=p.id
 ) rest where rest.value>0;
$$;

-- A settlement is a specific posted cash movement, not just a journal ID.
create or replace function forecast_match_valid(p_journal bigint,p_amount numeric,p_day date,p_asof date)
returns boolean language sql stable set search_path=public,pg_temp as $$
 select exists (
  select 1 from journals j
  where j.id=p_journal and j.on_date<=p_asof and abs(j.on_date-p_day)<=31
   and not (j.details ? 'claim')
   and ((p_amount<0 and j.kind in ('expense','fee','tax','card_payment','arisan_contribution','investment_buy'))
     or (p_amount>0 and (j.kind in ('income','dividend','interest','refund','reimbursement','investment_sell','arisan_payout')
      or j.source='wealth-settlement')))
   and p_amount=(select sum(p.delta) from postings p join accounts a on a.id=p.account
     where p.id=j.id and a.kind in ('bank','cash','wallet'))
 );
$$;

create function wealth_forecast(p_asof date,p_end date)
returns table(day date,title text,amount numeric,optional boolean,ref text)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select s.expected_on,a.name||' settlement',j.amount,false,'wealth-sale:'||j.id
 from wealth_sales s join journals j on j.id=s.trade join accounts a on a.id=j.credit
 left join journals settled on settled.id=s.settlement
 where j.on_date<=p_asof and (settled.on_date is null or settled.on_date>p_asof)
  and s.expected_on>p_asof and s.expected_on<=p_end
 union all
 select d.maturity,i.bank||' deposit maturity',d.projected_payout,false,'wealth-deposit:'||d.account
 from wealth_deposits(p_asof) d join deposit_terms i on i.account=d.account
 where d.projected_payout>0 and d.maturity>p_asof and d.maturity<=p_end
  and not exists(select 1 from wealth_sales s join journals j on j.id=s.trade where j.credit=d.account
   and j.on_date<=p_asof and s.expected_on=d.maturity)
 union all
 select c.due,c.name||' recovery scenario',c.recovery,true,'wealth-circle:'||c.id
 from wealth_circle(p_asof) c where c.recovery>0 and c.due>p_asof and c.due<=p_end;
$$;

alter function auto_forecast(date,date) rename to legacy_auto_forecast;
create function auto_forecast(p_asof date,p_end date)
returns table(day date,title text,amount numeric,optional boolean,ref text)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select f.* from legacy_auto_forecast(p_asof,p_end) f
 where not exists(select 1 from wealth_circle(p_asof) c where f.ref='arisan-payout:'||c.id)
  and not exists(select 1 from forecast_items o where o.reserve_key=f.ref)
 union all
 select w.* from wealth_forecast(p_asof,p_end) w
 where not exists(select 1 from forecast_items f where f.source_ref=w.ref or f.reserve_key=w.ref)
 order by 1,5;
$$;

create or replace function forecast_balance(p_asof date,p_end date,p_with_extra boolean)
returns table(day date,movement numeric,balance numeric,is_lowest boolean)
language sql stable set search_path=public,pg_temp as $$
with cash as (
 select coalesce(sum(p.delta),0) opening from postings p join accounts a on a.id=p.account
 where a.kind in ('bank','cash','wallet') and p.on_date<=p_asof
), flows as (
 select day,amount from auto_forecast(p_asof,p_end) where not optional or p_with_extra
 union all
 select on_date,amount from forecast_items
 where not forecast_match_valid(settled_by,amount,on_date,p_asof) and on_date>p_asof and on_date<=p_end and (not optional or p_with_extra)
 union all
 select r.due,sum(p.delta) from receivable_claims r join postings p on p.account=r.id and p.on_date<=p_asof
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

create function wealth_required_cash(p_asof date,p_end date)
returns table(ref text,title text,day date,amount numeric,plan text,estimated boolean)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with manual as (
  select coalesce(f.reserve_key,f.source_ref,'manual:'||f.id) ref,f.title,f.on_date as day,-f.amount amount,f.reserve_plan plan
  from forecast_items f where f.amount<0 and not f.optional and f.on_date>p_asof and f.on_date<=p_end
   and not forecast_match_valid(f.settled_by,f.amount,f.on_date,p_asof)
 ), card_date as (
  select a.id,a.name,k.bill_day,coalesce((
    select greatest(0,-sum(delta)) from postings p where p.account=a.id and p.on_date<=p_asof),0) debt
  from accounts a cross join lateral (
   select min((m+least(a.due_day,extract(day from (m+interval '1 month - 1 day'))::int)-1)::date) bill_day
   from generate_series(date_trunc('month',p_asof)::date,date_trunc('month',p_asof)+interval '1 month',interval '1 month') month(m0)
   cross join lateral (select m0::date m) d where a.due_day is not null and (m+least(a.due_day,extract(day from (m+interval '1 month - 1 day'))::int)-1)>=p_asof
  ) k
  where a.kind='credit'
 ), cards as (
  select 'card:'||c.id ref,c.name title,e.statement_due as day,least(c.debt,e.statement_left) amount,false estimated
  from card_date c cross join lateral (select * from card_statement_estimates
   where account=c.id and as_of<=p_asof order by as_of desc limit 1) e
  where e.verified and e.as_of=p_asof and e.statement_due is not null and e.statement_left is not null
  union all
  select 'card-unbilled:'||c.id,c.name,e.unbilled_due,least(greatest(0,c.debt-e.statement_left),e.unbilled),false
  from card_date c cross join lateral (select * from card_statement_estimates
   where account=c.id and as_of<=p_asof order by as_of desc limit 1) e
  where e.verified and e.as_of=p_asof and e.unbilled_due is not null and e.unbilled is not null and e.statement_left is not null
  union all
  select 'card:'||c.id,c.name,c.bill_day,c.debt,true
  from card_date c where not exists(select 1 from card_statement_estimates e where e.account=c.id and e.as_of=p_asof
   and e.verified and e.statement_due is not null and e.statement_left is not null)
 ), generated as (
  select c.ref,c.title,c.day,c.amount,null::text plan,c.estimated from cards c where c.amount>0 and c.day<=p_end
  union all
  select f.ref,f.title,f.day,-f.amount,case when f.ref like 'event:%' then substring(f.ref from 7) end,true
  from generated_obligations(p_asof,p_end) f where f.amount<0
   and (f.ref like 'routine:%:fixed' or f.ref like 'event:%' or f.ref like 'annual:%' or f.ref like 'arisan:%')
 )
 select m.*,false from manual m
 union all
 select g.* from generated g
 where not exists(select 1 from forecast_items f where f.reserve_key=g.ref or f.source_ref=g.ref)
  and not exists(select 1 from manual m where m.day=g.day and m.amount=g.amount and g.ref like 'card:%' and m.ref like 'manual:%');
$$;

create function wealth_report(p_asof date,p_horizon date,p_budget_category text)
returns jsonb language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
with holdings as materialized (select * from wealth_holdings(p_asof)),
 parts as materialized (select * from wealth_parts(p_asof)),
 circles as materialized (select * from wealth_circle(p_asof)),
 settings as (
  select distinct on(name) name,value::text::numeric amount from owner_setting_versions
   where effective<=p_asof and name in ('Essential Monthly Expenses (Rp)','Emergency Reserve Months','Minimum Cash Floor (Rp)')
   order by name,effective desc
 ), balances as (
  select a.id,a.name,a.kind,coalesce(sum(p.delta),0) total from accounts a
  left join postings p on p.account=a.id and p.on_date<=p_asof
  where a.kind in ('cash','bank','wallet','credit','arisan','receivable') group by a.id
 ), claims as (
  select id,name,kind,total nominal,null::numeric recovery from balances where kind='receivable' and total>0
  union all
  select b.id,b.name,b.kind, greatest(0,b.total-coalesce((select sum(c.legacy_offset) from circles c where c.account=b.id),0)),null
   from balances b where b.kind='arisan'
  union all
  select c.id,c.name,'circle_slot',c.claim,c.recovery from circles c
 ), balances_sum as (
  select coalesce(sum(total) filter(where kind in ('cash','bank','wallet') and total>0),0) liquid,
   coalesce(-sum(total) filter(where kind in ('cash','bank','wallet','credit') and total<0),0)
    +coalesce((select sum(obligation) from circles),0)
    +coalesce((select sum(greatest(0,coalesce((select sum(c.legacy_offset) from circles c where c.account=b.id),0)-b.total))
               from balances b where b.kind='arisan'),0) liabilities,
   exists(select 1 from balances b join accounts a on a.id=b.id where b.kind='credit' and b.total<0
    and a.due_day is null and not exists(select 1 from card_statement_estimates e where e.account=a.id
      and e.as_of=p_asof and e.verified and e.statement_due is not null)) unknown_debt_due,
   coalesce(sum(total) filter(where kind='credit' and total>0),0) credit_surplus
  from balances
 ), summaries as (
  select p.goal, sum(cost) cost,sum(gross) gross,sum(net) net,
   count(*) filter(where gross is null) unknown_current,count(*) filter(where net is null) unknown_net,
   count(*) filter(where net>0 and available_on is null) unknown_date,
   coalesce(sum(net) filter(where liquidity='available' and available_on<=p_asof),0) ready,
   coalesce(sum(net) filter(where liquidity in ('sale','settlement') and available_on is not null),0) sale,
   coalesce(sum(net) filter(where liquidity='locked' and available_on is not null),0) locked,
   coalesce(sum(net) filter(where liquidity='uncertain' or available_on is null),0) uncertain,
   max(available_on) filter(where net>0) last_available
  from parts p group by grouping sets ((goal),())
  having grouping(p.goal)=0
 ), protected as (
  select coalesce(sum(cost),0) cost,case when count(*)=0 then 0 else sum(gross) end gross,
   case when count(*)=0 then 0 else sum(net) end net,
   coalesce(sum(net) filter(where liquidity='available' and available_on<=p_asof),0) ready,
   coalesce(sum(net) filter(where liquidity in ('sale','settlement') and available_on is not null),0) sale,
   coalesce(sum(net) filter(where liquidity='locked' and available_on is not null),0) locked,
   coalesce(sum(net) filter(where liquidity='uncertain' or available_on is null),0) uncertain,
   count(*) filter(where gross is null) unknown_current,count(*) filter(where net is null) unknown_net,
   count(*) filter(where net>0 and available_on is null) unknown_date
  from parts where goal is not null
 ), goals as (
  select g.*,case when s.goal is null then 0 else s.cost end cost,
   case when s.goal is null then 0 else s.gross end gross,
   case when s.goal is null then 0 else s.net end net,
   coalesce(s.ready,0) ready,coalesce(s.sale,0) sale,coalesce(s.locked,0) locked,coalesce(s.uncertain,0) uncertain,
   coalesce(s.unknown_current,0) unknown_current,coalesce(s.unknown_net,0) unknown_net,coalesce(s.unknown_date,0) unknown_date,
   s.last_available,
   case when g.due is not null then coalesce((select sum(p.net) from parts p
      where p.goal=g.id and p.available_on<=g.due and p.liquidity<>'uncertain'),0) end net_by_due,
   coalesce((select sum(a.spending) from activity a where a.plan=g.plan and a.on_date<=p_asof),0) linked_spending
  from savings_goals g left join summaries s on s.goal=g.id
 ), dates as (
  select coalesce(p_horizon,least((select min(day) from generated_obligations(p_asof,p_asof+62)
   where amount>0 and ref like 'salary:%'),
   (select min(on_date) from forecast_items where reserve_key='salary' and amount>0 and on_date>p_asof
     and not forecast_match_valid(settled_by,amount,on_date,p_asof)))) horizon
 ), obligations as (
  select o.*,coalesce(g.ready,0) goal_ready,
   sum(o.amount) over(partition by o.plan order by o.day,o.ref) cumulative
  from dates d cross join lateral wealth_required_cash(p_asof,coalesce(d.horizon,p_asof)) o
   left join goals g on g.plan=o.plan
 ), reserve as (
  select coalesce(sum(amount-least(amount,greatest(0,goal_ready-(cumulative-amount)))),0) total,
   coalesce(bool_or(estimated),false) estimated from obligations
 ), cash as (
  select b.*,p.ready protected_ready,r.total reserve,r.estimated,d.horizon,
   greatest(0,b.liquid-p.ready-r.total) spendable,
   greatest(0,p.ready+r.total-b.liquid) shortfall
  from balances_sum b cross join protected p cross join reserve r cross join dates d
 ), pace as (
  select sum(greatest(0,k.safe)) budget from routine_calendar(date_trunc('month',p_asof)::date,p_asof) k
   where k.mode<>'fixed' and (p_budget_category is null or category=p_budget_category)
 ), portfolio as (
  select case when count(*)=0 then 0 else sum(current_value) end gross,sum(liquidation_value) net,
   coalesce(sum(remaining_basis),0) basis,sum(unrealized) unrealized,coalesce(sum(realized),0) realized,
   coalesce(sum(net_dividend),0) dividend,coalesce(sum(net_interest),0) interest,
   coalesce(sum(unsettled_proceeds),0) pending,count(*) filter(where current_value is null) unvalued,
   count(*) filter(where liquidation_value is null) unquoted from holdings
 )
 select jsonb_build_object(
  'asOf',p_asof,'holdings',coalesce((select jsonb_agg(jsonb_build_object(
   'account',account,'name',name,'instrument',instrument,'quantityMode',quantity_mode,'quantity',quantity::text,
   'remainingBasis',remaining_basis::text,'averageCost',average_cost::text,'currentValue',current_value::text,
   'valuationOn',valuation_on,'valuationMethod',valuation_method,'valuationStatus',valuation_status,
   'latestObservation',latest_observation::text,'estimatedNet',liquidation_value::text,'liquidity',liquidity,
   'availableOn',available_on,'unrealized',unrealized::text,'unrealizedPct',unrealized_pct::text,'realized',realized::text,
   'netDividend',net_dividend::text,'netInterest',net_interest::text,'settledProceeds',settled_proceeds::text,
   'unsettledProceeds',unsettled_proceeds::text,'feesAndTaxes',fees_and_taxes::text,
   'tradeCostsIncomplete',exists(select 1 from journals j where j.source='wealth-trade' and j.on_date<=p_asof
      and (j.debit=holdings.account or j.credit=holdings.account) and (j.details->>'fees' is null or j.details->>'taxes' is null)),
   'terms',(select jsonb_build_object('availableOn',i.available_on,'settlementDays',i.settlement_days)
      from wealth_instruments i where i.account=holdings.account)) order by account) from holdings),'[]'),
  'settlements',coalesce((select jsonb_agg(jsonb_build_object('trade',j.id::text,'account',j.credit,
   'cash',j.debit,'tradeOn',j.on_date,'expectedOn',s.expected_on,'netProceeds',j.amount::text,
   'settledOn',case when st.on_date<=p_asof then st.on_date end,
   'settlementJournal',case when st.on_date<=p_asof then st.id::text end,
   'status',case when st.on_date<=p_asof then 'settled' when s.expected_on is null then 'date_unknown'
    when s.expected_on<p_asof then 'overdue' else 'pending' end) order by j.on_date,j.id)
   from wealth_sales s join journals j on j.id=s.trade left join journals st on st.id=s.settlement where j.on_date<=p_asof),'[]'),
  'cashAccounts',coalesce((select jsonb_agg(jsonb_build_object('account',b.id,'name',b.name,
   'location',case when a.broker_for is not null then 'broker' else b.kind end,'balance',b.total::text,
   'brokerFor',a.broker_for,'liquidity','available') order by b.id)
   from balances b join accounts a on a.id=b.id where b.kind in ('bank','cash','wallet')),'[]'),
  'allocations',coalesce((select jsonb_agg(jsonb_build_object(
   'account',account,'goal',goal,'quantity',quantity::text,'cost',cost::text,'currentValue',gross::text,
   'estimatedNet',net::text,'availableOn',available_on,'liquidity',liquidity) order by account,goal,liquidity) from parts),'[]'),
  'portfolio',jsonb_build_object('currentValue',pf.gross::text,'estimatedNet',pf.net::text,'remainingBasis',pf.basis::text,
   'unrealized',pf.unrealized::text,'realized',pf.realized::text,'netDividend',pf.dividend::text,'netInterest',pf.interest::text,
   'unsettledProceeds',pf.pending::text,'unvalued',pf.unvalued,'unquoted',pf.unquoted,'provisional',pf.unvalued>0),
  'goals',coalesce((select jsonb_agg(jsonb_build_object(
   'id',id,'name',name,'target',target::text,'due',due,'emergency',emergency,'plan',plan,'archived',archived,
   'cost',cost::text,'currentValue',gross::text,'estimatedNet',net::text,'readyNow',ready::text,'needsSaleOrSettlement',sale::text,
   'locked',locked::text,'uncertain',uncertain::text,'availableOn',case when unknown_date+unknown_net=0 then last_available end,
   'progressPct',round(net*100/target,6)::text,'shortfall',case when net is not null then greatest(0,target-net)::text end,'linkedSpending',linked_spending::text,
   'netByDue',net_by_due::text,'shortfallByDue',case when due is not null then greatest(0,target-net_by_due)::text end,
   'contributionTargetMet',cost>=target,'unknownCurrent',unknown_current,'unknownNet',unknown_net,'unknownDate',unknown_date,
   'provisional',unknown_current+unknown_net+unknown_date>0) order by id) from goals),'[]'),
  'protectedFunds',jsonb_build_object('cost',p.cost::text,'currentValue',p.gross::text,'estimatedNet',p.net::text,
   'readyNow',p.ready::text,'needsSaleOrSettlement',p.sale::text,'locked',p.locked::text,'uncertain',p.uncertain::text,
   'unknownCurrent',p.unknown_current,'unknownNet',p.unknown_net,'unknownDate',p.unknown_date,
   'provisional',p.unknown_current+p.unknown_net+p.unknown_date>0),
  'cash',jsonb_build_object('liquid',c.liquid::text,'earmarkedLiquid',c.protected_ready::text,'requiredReserve',c.reserve::text,
   'horizon',c.horizon,'spendable',c.spendable::text,'shortfall',c.shortfall::text,
   'budgetRemaining',pace.budget::text,'budgetCategory',p_budget_category,
   'safeToSpend',case when c.horizon is not null and pace.budget is not null then
    least(c.spendable,pace.budget,greatest(0,c.spendable-coalesce((select amount from settings where name='Minimum Cash Floor (Rp)'),0)))::text end,
   'provisional',c.horizon is null or c.estimated or c.unknown_debt_due,'unknownDebtDue',c.unknown_debt_due,
   'obligations',coalesce((select jsonb_agg(jsonb_build_object('ref',ref,'title',title,'day',day,'amount',amount::text,
    'coveredByGoal',least(amount,greatest(0,goal_ready-(cumulative-amount)))::text,'estimated',estimated) order by day,ref) from obligations),'[]')),
  'netWorth',jsonb_build_object(
   'conservative',(c.liquid+c.credit_surplus+coalesce(pf.gross,0)+pf.pending-c.liabilities)::text,
   'nominal',(c.liquid+c.credit_surplus+coalesce(pf.gross,0)+pf.pending-c.liabilities+cl.nominal)::text,
   'liabilities',c.liabilities::text,'atRisk',cl.nominal::text,'explicitRecovery',cl.recovery::text,
   'recoveryScenario',case when cl.recovery is not null then
    (c.liquid+c.credit_surplus+coalesce(pf.gross,0)+pf.pending-c.liabilities+cl.recovery)::text end,
   'provisional',pf.unvalued>0 or exists(select 1 from circles where obligation is null)),
  'claims',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'kind',kind,'nominal',nominal::text,
   'recovery',recovery::text) order by kind,id) from claims where nominal>0),'[]'),
  'circles',coalesce((select jsonb_agg(jsonb_build_object('id',id,'account',account,'name',name,'due',due,'paidIn',paid::text,
   'received',received::text,'writtenOff',written_off::text,'expectedPayout',expected_payout::text,'claim',claim::text,
   'obligation',obligation::text,'recovery',recovery::text) order by id) from circles),'[]'),
  'deposits',coalesce((select jsonb_agg(jsonb_build_object('account',d.account,'bank',t.bank,'principal',d.principal::text,
   'opened',t.opened,'maturity',d.maturity,'annualRate',t.annual_rate::text,'interestTax',t.interest_tax::text,
   'termYearFraction',t.term_year_fraction::text,'payout',t.payout,'rollover',t.rollover,'early',t.early,
   'penaltyRate',t.penalty_rate::text,'forfeitInterest',t.forfeit_interest,'capitalizationPeriods',t.capitalization_periods,
   'projectedInterest',d.projected_interest::text,'projectedPayout',d.projected_payout::text,
   'earlyRedemption',d.redemption::text,'earlyRedemptionOn',d.redemption_day,'status',d.status) order by d.account)
   from wealth_deposits(p_asof) d join deposit_terms t on t.account=d.account),'[]'),
  'emergency',jsonb_build_object(
   'readyNow',(select coalesce(sum(ready),0)::text from goals where emergency),
   'monthlyEssentialExpenses',(select amount::text from settings where name='Essential Monthly Expenses (Rp)' and amount>0),
   'targetMonths',(select amount::text from settings where name='Emergency Reserve Months' and amount>0),
   'runwayMonths',round((select coalesce(sum(ready),0) from goals where emergency)/
     (select amount from settings where name='Essential Monthly Expenses (Rp)' and amount>0),6)::text)
 )
 from cash c cross join protected p cross join portfolio pf cross join pace
 cross join lateral (select coalesce(sum(nominal),0) nominal,sum(recovery) recovery from claims) cl;
$$;

revoke all on wealth_instruments,deposit_terms,savings_goals,wealth_allocations,wealth_sales,wealth_sale_allocations,wealth_requests from public;
revoke execute on function wealth_decimal(text),wealth_quantity(text,date),wealth_allocated(text,date),wealth_capacity(text,date),
 wealth_check_allocations(text,date),wealth_before_journal(),wealth_after_journal(),wealth_mark(),wealth_circle_opening_guard(),wealth_circle(date),
 wealth_command(jsonb,text,date),wealth_deposits(date),wealth_holdings(date),wealth_parts(date),wealth_forecast(date,date),
 legacy_auto_forecast(date,date),auto_forecast(date,date),wealth_required_cash(date,date),wealth_report(date,date,text) from public;
