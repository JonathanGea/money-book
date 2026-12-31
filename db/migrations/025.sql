alter table valuations add column unit_price numeric check(unit_price>=0 and unit_price<>'NaN'::numeric);

create table wealth_observation_versions (
 version bigint generated always as identity primary key,
 account text not null references accounts,
 on_date date not null,
 observed jsonb not null,
 recorded_at timestamptz not null default clock_timestamp()
);
insert into wealth_observation_versions(account,on_date,observed)
 select account,on_date,to_jsonb(v) from valuations v;

create function wealth_observation_log() returns trigger language plpgsql security definer
set search_path=pg_catalog,public,pg_temp as $$
begin
 if tg_op='INSERT' or to_jsonb(old)<>to_jsonb(new) then
  insert into wealth_observation_versions(account,on_date,observed) values(new.account,new.on_date,to_jsonb(new));
 end if;
 return new;
end $$;
create trigger wealth_observation_log after insert or update on valuations for each row execute function wealth_observation_log();

create table wealth_terms_versions (
 version bigint generated always as identity primary key,
 kind text not null check(kind in ('deposit','circle')),
 subject text not null,
 effective date not null,
 terms jsonb not null,
 recorded_at timestamptz not null default clock_timestamp()
);
create index wealth_terms_by_date on wealth_terms_versions(kind,subject,effective desc,version desc);
insert into wealth_terms_versions(kind,subject,effective,terms)
 select 'deposit',account,opened,to_jsonb(d) from deposit_terms d
 union all select 'circle',id,managed_from,to_jsonb(s) from arisan_slots s where managed_from is not null;

create function wealth_terms_log() returns trigger language plpgsql security definer
set search_path=pg_catalog,public,pg_temp as $$
declare group_kind text:=tg_argv[0];
declare identifier text;
declare effective_on date;
declare prior wealth_terms_versions;
declare new_terms jsonb:=to_jsonb(new);
begin
 if group_kind='circle' and new_terms->>'managed_from' is null then return new;end if;
 identifier=case group_kind when 'deposit' then new_terms->>'account' else new_terms->>'id' end;
 select * into prior from wealth_terms_versions where kind=group_kind and subject=identifier order by effective desc,version desc limit 1;
 if prior.terms=new_terms then return new;end if;
 effective_on=coalesce(nullif(current_setting('moneybook.terms_date',true),'')::date,
   (now() at time zone 'Asia/Jakarta')::date);
 if effective_on<coalesce(prior.effective,
    case group_kind when 'deposit' then (new_terms->>'opened')::date else (new_terms->>'managed_from')::date end) then
  raise exception using errcode='22023',message='Effective dates must follow recorded terms and the opening or management date';
 end if;
 insert into wealth_terms_versions(kind,subject,effective,terms) values(group_kind,identifier,effective_on,new_terms);
 return new;
end $$;
create trigger wealth_deposit_terms_log after insert or update on deposit_terms for each row execute function wealth_terms_log('deposit');
create trigger wealth_circle_terms_log after insert or update on arisan_slots for each row execute function wealth_terms_log('circle');

create function deposit_terms_at(p_asof date) returns setof deposit_terms
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select (jsonb_populate_record(null::deposit_terms,v.terms)).*
 from (select distinct on(subject) terms from wealth_terms_versions
  where kind='deposit' and effective<=p_asof order by subject,effective desc,version desc) v;
$$;

create function circle_terms_at(p_asof date) returns setof arisan_slots
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select (jsonb_populate_record(null::arisan_slots,v.terms)).*
 from (select distinct on(subject) terms from wealth_terms_versions
  where kind='circle' and effective<=p_asof order by subject,effective desc,version desc) v;
$$;


create or replace function wealth_deposits(p_asof date)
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
  from deposit_terms_at(p_asof) d where d.opened<=p_asof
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

create or replace function wealth_circle(p_asof date)
returns table(id text,account text,name text,due date,paid numeric,received numeric,
 written_off numeric,expected_payout numeric,claim numeric,obligation numeric,recovery numeric,legacy_offset numeric)
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 with slot as (
  select s.*,s.opening_paid+coalesce(m.paid,0) paid,
   s.opening_received+coalesce(m.received,0) received,coalesce(m.loss,0) loss
  from circle_terms_at(p_asof) s left join lateral (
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

create or replace function wealth_command(p jsonb,p_ref text,p_today date) returns jsonb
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

 if action in ('deposit','circle_terms') then
  if (p->>'effective')::date>p_today then
   raise exception using errcode='22023',message='Terms must be effective through today';
  end if;
  perform set_config('moneybook.terms_date',coalesce((p->>'effective')::date,p_today)::text,true);
 end if;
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
   if p ? 'exit_breakdown' then
    if jsonb_typeof(p->'exit_breakdown')<>'object' then
     raise exception using errcode='22023',message='Exit breakdown must be an object';
    end if;
    if exists(select 1 from jsonb_each(p->'exit_breakdown') e where e.key not in ('commission','penalty','spread','withholding','other','forfeitedInterest')
      or jsonb_typeof(e.value)<>'string' or wealth_decimal(e.value#>>'{}') is null) then
     raise exception using errcode='22023',message='Use supported exit labels and decimal strings';
    end if;
    payload=payload||jsonb_build_object('exit_breakdown',p->'exit_breakdown');
   end if;
   if inst.instrument='deposit' then
    if not exists(select 1 from deposit_terms_at(day) where account=asset and day>=opened and (day>=maturity or early='allowed')) then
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
  if day is null or amount is null or amount<=0 or not exists(select 1 from deposit_terms_at(day) d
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

 if action in ('deposit','circle_terms') then
  perform set_config('moneybook.terms_date','',true);
 end if;
 if j is not null then result=result||jsonb_build_object('journal',j::text);end if;
 insert into wealth_requests values(p_ref,p,result);
 return result;
end $$;


create or replace function wealth_report(p_asof date,p_horizon date,p_budget_category text)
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
   'unitPrice',(select case when v.verified and holdings.quantity_mode='units' and holdings.valuation_status='current' then v.unit_price::text end
      from valuations v where v.account=holdings.account and v.on_date=holdings.valuation_on),
   'disposedBasis',(select sum((j.details->>'cost_basis')::numeric)::text from journals j
      where j.credit=holdings.account and j.kind='investment_sell' and j.on_date<=p_asof),
   'realizedPct',(select round(holdings.realized*100/nullif(sum((j.details->>'cost_basis')::numeric),0),6)::text
      from journals j where j.credit=holdings.account and j.kind='investment_sell' and j.on_date<=p_asof),
   'latestObservation',latest_observation::text,'estimatedNet',liquidation_value::text,'liquidity',liquidity,
   'availableOn',available_on,'unrealized',unrealized::text,'unrealizedPct',unrealized_pct::text,'realized',realized::text,
   'netDividend',net_dividend::text,'netInterest',net_interest::text,'settledProceeds',settled_proceeds::text,
   'unsettledProceeds',unsettled_proceeds::text,'feesAndTaxes',fees_and_taxes::text,
   'tradeCostsIncomplete',exists(select 1 from journals j where j.source='wealth-trade' and j.on_date<=p_asof
      and (j.debit=holdings.account or j.credit=holdings.account) and (j.details->>'fees' is null or j.details->>'taxes' is null)),
   'terms',(select jsonb_build_object('availableOn',i.available_on,'settlementDays',i.settlement_days)
      from wealth_instruments i where i.account=holdings.account)) order by account) from holdings),'[]'),
  'settlements',coalesce((select jsonb_agg(jsonb_build_object('trade',j.id::text,'account',j.credit,
   'cash',j.debit,'tradeOn',j.on_date,'expectedOn',s.expected_on,'netProceeds',j.amount::text,'fees',j.details->>'fees','taxes',j.details->>'taxes','exitBreakdown',j.details->'exit_breakdown',
   'disposedBasis',j.details->>'cost_basis',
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
  'deposits',coalesce((select jsonb_agg(jsonb_build_object('account',d.account,'bank',t.bank,'principal',d.principal::text,'contractPrincipal',t.principal::text,
   'opened',t.opened,'maturity',d.maturity,'annualRate',t.annual_rate::text,'interestTax',t.interest_tax::text,
   'termYearFraction',t.term_year_fraction::text,'payout',t.payout,'rollover',t.rollover,'early',t.early,
   'penaltyRate',t.penalty_rate::text,'forfeitInterest',t.forfeit_interest,'capitalizationPeriods',t.capitalization_periods,
   'projectedInterest',d.projected_interest::text,'projectedPayout',d.projected_payout::text,
   'earlyRedemption',d.redemption::text,'earlyRedemptionOn',d.redemption_day,'status',d.status) order by d.account)
   from wealth_deposits(p_asof) d join deposit_terms_at(p_asof) t on t.account=d.account),'[]'),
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


-- Preserve exact numeric observations across the JavaScript JSON boundary.
create function wealth_evidence_decimals(p_record jsonb,p_fields text[]) returns jsonb
language sql immutable strict set search_path=pg_catalog,public,pg_temp as $$
 select jsonb_object_agg(key,case when key=any(p_fields) and jsonb_typeof(value)='number'
  then to_jsonb(value#>>'{}') else value end) from jsonb_each(p_record);
$$;

create function wealth_evidence_history(p_subject text) returns jsonb
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select jsonb_build_object(
  'terms',coalesce((select jsonb_agg(jsonb_build_object(
   'version',version::text,'kind',kind,'effective',effective,'terms',
   wealth_evidence_decimals(terms,array['principal','annual_rate','interest_tax','term_year_fraction','penalty_rate',
    'payout_right','opening_paid','opening_received','incurred_total','recovery_quote']),'recordedAt',recorded_at) order by effective desc,version desc)
   from wealth_terms_versions where subject=p_subject),'[]'),
  'goalPlan',coalesce((select jsonb_agg(jsonb_build_object(
   'ref',ref,'effective',effective,'settings',payload,'recordedAt',recorded_at) order by effective desc,recorded_at desc,ref)
   from goal_plan_versions where goal=p_subject),'[]'),
  'observations',coalesce((select jsonb_agg(jsonb_build_object(
   'version',version::text,'date',on_date,'observation',wealth_evidence_decimals(observed,array['value','units','unit_price','net_quote','exit_cost','captured_journal']),'recordedAt',recorded_at) order by on_date desc,version desc)
   from wealth_observation_versions where account=p_subject),'[]'));
$$;
revoke all on wealth_terms_versions,wealth_observation_versions from public;
revoke execute on function wealth_evidence_decimals(jsonb,text[]),wealth_terms_log(),wealth_observation_log(),deposit_terms_at(date),circle_terms_at(date),wealth_evidence_history(text) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function wealth_evidence_history(text) to moneybook_app;
 end if;
end $$;
