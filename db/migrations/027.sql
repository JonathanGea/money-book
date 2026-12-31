create function goal_plan_compute(p_asof date,p_end date,p_scenario jsonb,p_optional jsonb) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public,pg_temp as $$
declare cycle record;
declare goal_row record;
declare flow record;
declare goals jsonb;
declare remaining jsonb:='{}';
declare schedule jsonb:='[]';
declare allocations jsonb;
declare capacity numeric;
declare allocated numeric;
declare required numeric;
declare left_to_fund numeric;
declare balance numeric;
declare spend_floor numeric;
declare month_income numeric;
declare month_cost numeric;
declare month_required numeric;
declare minimum_balance numeric;
declare initial_balance numeric;
declare first_gap date;
declare cycle_start date;
declare flows jsonb;
declare scenarios jsonb;
declare selected jsonb;
declare base_balance numeric;
declare base_minimum numeric;
declare optional_total numeric;
declare goal_capacity numeric;
declare funded numeric;
begin
 if p_end<p_asof or p_end>p_asof+interval '5 years' or jsonb_typeof(p_scenario)<>'array'
  or jsonb_array_length(p_scenario)>100 then
  raise exception using errcode='22023',message='Choose a horizon through five years and an array of goal scenarios';
 end if;
 if exists(select 1 from jsonb_array_elements(p_scenario) s
  where jsonb_typeof(s)<>'object' or not exists(select 1 from savings_goals g where g.id=s->>'goal' and not g.archived)
   or (s ? 'target' and coalesce(wealth_decimal(s->>'target'),0)<=0)
   or (s ? 'priority' and coalesce((s->>'priority')::int,0) not between 1 and 9999)
   or (s ? 'due' and (s->>'due')::date is null)
   or (s ? 'contribution' and wealth_decimal(s->>'contribution') is null))
  or (select count(*)<>count(distinct x->>'goal') from jsonb_array_elements(p_scenario) x) then
  raise exception using errcode='22023',message='Each scenario needs a unique active goal and valid overrides';
 end if;
 -- Manual IDs are stable even when the display title or reserve key changes.
 select coalesce(jsonb_agg(jsonb_build_object('day',day,'title',title,'amount',amount::text,
  'ref',ref,'status',status,'sourceKey',source_key) order by day,ref),'[]')
 into scenarios from (
  select a.day,a.title,a.amount,a.ref,'uncertain' status,regexp_replace(a.ref,'^(wealth-circle|arisan-payout):','circle:') source_key
  from auto_forecast(p_asof,p_end) a
  where (a.optional or a.ref like 'arisan-payout:%') and a.amount>0
   and not exists(select 1 from forecast_items f where f.arisan_slot is not null
    and f.amount>0 and f.on_date>p_asof and f.on_date<=p_end
    and a.ref in ('wealth-circle:'||f.arisan_slot,'arisan-payout:'||f.arisan_slot))
  union all
  select f.on_date,f.title,f.amount,'manual:'||f.id,
   case when forecast_match_valid(f.settled_by,f.amount,f.on_date,p_asof) then 'posted'
        when f.settled_by is not null or exists(
         select 1 from journals j where j.kind='arisan_payout' and j.details->>'slot'=f.arisan_slot
          and j.on_date<=p_asof and abs(j.on_date-f.on_date)<=31
        ) then 'review' else 'uncertain' end,
   coalesce('circle:'||f.arisan_slot,
    regexp_replace(coalesce(f.reserve_key,f.source_ref),'^(wealth-circle|arisan-payout):','circle:'),'manual:'||f.id)
  from forecast_items f
  where f.optional and f.amount>0 and f.on_date>p_asof and f.on_date<=p_end
 ) extras;

 if jsonb_typeof(p_optional) is distinct from 'array' or jsonb_array_length(p_optional)>100 then
  raise exception using errcode='22023',message='Choose up to 100 optional forecast inputs';
 end if;
 if exists(select 1 from jsonb_array_elements(p_optional) p
  where jsonb_typeof(p)<>'object' or coalesce(p->>'ref','')=''
   or (p ? 'amount' and jsonb_typeof(p->'amount')<>'string')
   or (p ? 'date' and coalesce(p->>'date','') !~ '^\d{4}-\d{2}-\d{2}$')
   or not exists(select 1 from jsonb_array_elements(scenarios) a where a->>'ref'=p->>'ref'))
  or (select count(*)<>count(distinct p->>'ref') from jsonb_array_elements(p_optional) p) then
  raise exception using errcode='22023',message='Choose unique optional forecast references within the horizon and decimal string overrides';
 end if;

 select coalesce(jsonb_agg(a || jsonb_build_object(
   'amount',coalesce(wealth_decimal(p->>'amount'),(a->>'amount')::numeric)::text,
   'scheduledAmount',a->>'amount',
   'includedAmount',case when a->>'status'='uncertain'
    then coalesce(wealth_decimal(p->>'amount'),(a->>'amount')::numeric)::text else '0' end,
   'date',coalesce(p->>'date',a->>'day'))
   order by coalesce(p->>'date',a->>'day'),a->>'ref'),'[]')
 into selected
 from jsonb_array_elements(p_optional) p
 join jsonb_array_elements(scenarios) a on a->>'ref'=p->>'ref';

 if exists(select 1 from jsonb_array_elements(selected) a
  group by a->>'sourceKey' having count(*)>1) then
  raise exception using errcode='22023',message='Choose only one optional input for each forecast source or Savings Circle slot';
 end if;
 if exists(select 1 from jsonb_array_elements(selected) a
  where (a->>'date')::date<=p_asof or (a->>'date')::date>p_end) then
  raise exception using errcode='22023',message='Optional receipt dates must fall within the future horizon';
 end if;
 select coalesce((select value::text::numeric from owner_setting_versions
   where name='Minimum Cash Floor (Rp)' and effective<=p_asof order by effective desc limit 1),0) into spend_floor;
 select coalesce(sum(net),0) into balance from wealth_parts(p_asof)
  where goal is null and liquidity='available' and available_on<=p_asof;
 initial_balance=balance;
 -- Reuse the reconciled required-reserve stream and add flexible/daily budget flows.
 with req as (
  select o.*,o.amount-least(o.amount,greatest(0,coalesce(
    (select sum(w.net) from savings_goals g join wealth_parts(p_asof) w on w.goal=g.id
     where g.plan=o.plan and w.liquidity='available' and w.available_on<=p_asof),0)-
    coalesce(sum(o.amount) over(partition by o.plan order by o.day,o.ref rows between unbounded preceding and 1 preceding),0))) net
  from wealth_required_cash(p_asof,p_end) o
 ), manual_income as (
  select f.on_date,f.amount,f.reserve_key from forecast_items f
  where not f.optional and f.amount>0 and f.on_date>p_asof and f.on_date<=p_end
   and (f.reserve_key='salary' or f.reserve_key like 'salary:%' or f.reserve_key like 'confirmed-income:%')
   and not forecast_match_valid(f.settled_by,f.amount,f.on_date,p_asof)
 ), events as (
  select day,-net amount,false pay_cycle,'obligation' kind,plan from req
  union all select day,amount,false,'routine',null::text from generated_obligations(p_asof,p_end)
   where amount<0 and (ref like 'routine-day:%' or ref like 'routine:%:flexible')
    and not exists(select 1 from forecast_items f where f.reserve_key=ref)
  union all select f.on_date,f.amount,f.reserve_key='salary' or f.reserve_key like 'salary:%','confirmed_income',null::text from manual_income f
  union all select g.day,g.amount,true,'salary',null::text from generated_obligations(p_asof,p_end) g
   where g.amount>0 and g.ref like 'salary:%' and not exists(select 1 from manual_income f
    where (f.reserve_key='salary' or f.reserve_key like 'salary:%') and date_trunc('month',f.on_date)=date_trunc('month',g.day))
  union all select (a->>'date')::date,(a->>'includedAmount')::numeric,false,'optional_income',null::text
   from jsonb_array_elements(selected) a where (a->>'includedAmount')::numeric>0
 )
 select coalesce(jsonb_agg(to_jsonb(events)),'[]') into flows from events;

 with configured as (
  select g.id,g.name,g.plan,g.due original_due,s.payload settings,s.effective,o.value overrides,
   coalesce((o.value->>'due')::date,g.due) due,
   coalesce((o.value->>'priority')::integer,(s.payload->>'priority')::integer,case when g.emergency then 1 else 100 end) priority,
   coalesce(wealth_decimal(o.value->>'contribution'),wealth_decimal(s.payload->>'contribution')) contribution,
   g.target nominal,coalesce(s.payload->>'mode','nominal') mode
  from savings_goals g left join lateral (
   select v.payload,v.effective from goal_plan_versions v where v.goal=g.id and v.effective<=p_asof
    order by v.effective desc,v.recorded_at desc,v.ref desc limit 1
  ) s on true left join lateral (select value from jsonb_array_elements(p_scenario) where value->>'goal'=g.id) o on true
  where not g.archived
 ), targets as (
  select c.*,coalesce(wealth_decimal(overrides->>'target'),case when mode='nominal' then nominal else
   goal_price(wealth_decimal(settings->>'basePrice'),(settings->>'growthRate')::numeric,(settings->>'baseDate')::date,due) end) target
  from configured c
 ), inputs as (
  select t.*,a.ready,a.estimated,a.unknown,
   coalesce((select -sum((x->>'amount')::numeric) from jsonb_array_elements(flows) x
    where x->>'kind'='obligation' and x->>'plan'=t.plan and (x->>'day')::date<=t.due),0) linked_commitment,
   (select count(distinct (x->>'day')::date) from jsonb_array_elements(flows) x
    where (x->>'pay_cycle')::boolean and (x->>'day')::date<=t.due) cycles
  from targets t cross join lateral (
   select coalesce(sum(w.net) filter(where liquidity='available' and available_on<=p_asof),0) ready,
    coalesce(sum(w.net) filter(where available_on<=t.due and liquidity<>'uncertain'),0) estimated,
    count(*) filter(where w.net is null or w.available_on is null or w.liquidity='uncertain') unknown
   from wealth_parts(p_asof) w where w.goal=t.id
  ) a
 ), amounts as (
  select *,case when target is not null and due is not null then greatest(0,target-estimated) end gap,
   case when target is not null and due is not null then greatest(0,target-estimated-linked_commitment) end planning_gap
  from inputs
 )
 select coalesce(jsonb_agg(jsonb_build_object('goal',id,'name',name,'plan',plan,'due',due,'originalDue',original_due,
  'priority',priority,'mode',mode,'nominalTarget',nominal::text,'target',target::text,'assumptions',settings,
  'assumptionsEffective',effective,'ready',ready::text,'estimatedByDue',estimated::text,'unknownAssets',unknown,
  'gap',gap::text,'planningGap',planning_gap::text,'linkedForecastCommitment',linked_commitment::text,
  'eligibleCycles',cycles,'recommended',case when cycles>0 then ceil(planning_gap/cycles)::text end,
  'contribution',contribution::text,'status',case when target is null then 'unknown_target' when due is null then 'missing_date'
    when gap=0 then 'funded' when planning_gap=0 then 'linked_commitment' when due<=p_asof then 'overdue' when due>p_end then 'outside_horizon'
    when cycles=0 then 'no_salary' when unknown>0 then 'partial' else 'estimated' end)
  order by priority,due nulls last,id),'[]') into goals from amounts;

 select coalesce(jsonb_object_agg(g->>'goal',g->>'planningGap'),'{}') into remaining from jsonb_array_elements(goals) g;
 cycle_start=p_asof+1;
 for cycle in
  select day as payday,coalesce(lead(day) over(order by day)-1,p_end) cycle_end
  from (select distinct (x->>'day')::date as day from jsonb_array_elements(flows) x where (x->>'pay_cycle')::boolean) paydays
 loop
  -- Expenses before a payday still reduce the actual operating buffer.
  select balance+coalesce(sum((x->>'amount')::numeric),0) into balance from jsonb_array_elements(flows) x
   where (x->>'day')::date>=cycle_start and (x->>'day')::date<cycle.payday;
  select coalesce(sum((x->>'amount')::numeric),0) into optional_total
   from jsonb_array_elements(flows) x where x->>'kind'='optional_income'
   and (x->>'day')::date>=cycle_start and (x->>'day')::date<cycle.payday;
  base_balance=balance-optional_total;
  month_income=optional_total;month_cost=0;minimum_balance=null;base_minimum=null;
  for flow in
   select (x->>'day')::date as day,
    coalesce(sum((x->>'amount')::numeric) filter(where (x->>'amount')::numeric>0),0) income,
    coalesce(-sum((x->>'amount')::numeric) filter(where (x->>'amount')::numeric<0),0) expense,
    coalesce(sum((x->>'amount')::numeric) filter(where x->>'kind'='optional_income'),0) optional_amount
   from jsonb_array_elements(flows) x where (x->>'day')::date between cycle.payday and cycle.cycle_end
   group by 1 order by 1
  loop
   month_income=month_income+flow.income;
   month_cost=month_cost+flow.expense;
   balance=balance+flow.income-flow.expense;
   minimum_balance=least(minimum_balance,balance);
   base_balance=base_balance+flow.income-flow.expense-flow.optional_amount;
   base_minimum=least(base_minimum,base_balance);
   optional_total=optional_total+flow.optional_amount;
  end loop;
  capacity=greatest(0,least(month_income-month_cost,minimum_balance-spend_floor));
  month_required=0;allocated=0;allocations='[]';
  for goal_row in select g from jsonb_array_elements(goals) g
   where (g->>'due')::date>=cycle.payday and g->>'gap' is not null and g->>'status'<>'outside_horizon'
  loop
   left_to_fund=(remaining->>(goal_row.g->>'goal'))::numeric;
   required=least(left_to_fund,coalesce((goal_row.g->>'contribution')::numeric,(goal_row.g->>'recommended')::numeric,0));
   if required>0 then
    -- A late receipt can improve the cycle, but cannot meet an earlier deadline.
    select least(capacity,greatest(0,least(month_income-optional_total-month_cost,base_minimum-spend_floor))
      +coalesce(sum((x->>'amount')::numeric),0)) into goal_capacity
     from jsonb_array_elements(flows) x
     where x->>'kind'='optional_income' and (x->>'day')::date between cycle_start
      and least(cycle.cycle_end,(goal_row.g->>'due')::date);
    funded=least(required,greatest(0,goal_capacity-allocated));
    month_required=month_required+required;
    remaining=jsonb_set(remaining,array[goal_row.g->>'goal'],to_jsonb((left_to_fund-funded)::text));
    allocations=allocations||jsonb_build_array(jsonb_build_object('goal',goal_row.g->>'goal','requested',required::text,
     'funded',funded::text));
    allocated=allocated+funded;
   end if;
  end loop;
  if month_required>allocated and first_gap is null then first_gap=cycle.payday;end if;
  balance=balance-allocated;
  schedule=schedule||jsonb_build_array(jsonb_build_object('payday',cycle.payday,'through',cycle.cycle_end,
   'optionalIncome',optional_total::text,'income',month_income::text,'obligations',month_cost::text,'surplus',capacity::text,
   'requested',month_required::text,'allocated',allocated::text,'gap',(month_required-allocated)::text,'goals',allocations));
  cycle_start=cycle.cycle_end+1;
 end loop;
 return jsonb_build_object('asOf',p_asof,'through',p_end,'goals',goals,'cycles',schedule,'firstFundingGap',first_gap,
  'selectedOptionalIncome',selected,'goalRemaining',remaining,'openingOperatingCash',initial_balance::text,'cashFloor',spend_floor::text,'optionalIncome',scenarios,
  'provisional',jsonb_array_length(schedule)=0 or (wealth_report(p_asof,p_asof,null)->'cash'->>'unknownDebtDue')::boolean
  or exists(select 1 from jsonb_array_elements(goals) g where g->>'status' in ('partial','unknown_target','missing_date','no_salary','outside_horizon')));
end $$;

create or replace function goal_plan_report(p_asof date,p_end date,p_scenario jsonb default '[]') returns jsonb
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select goal_plan_compute(p_asof,p_end,p_scenario,'[]');
$$;

create function goal_plan_compare(p_asof date,p_end date,p_goals jsonb,p_optional jsonb) returns jsonb
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select jsonb_build_object(
  'base',goal_plan_compute(p_asof,p_end,'[]','[]')||jsonb_build_object('estimate','base'),
  'scenario',goal_plan_compute(p_asof,p_end,p_goals,p_optional)||jsonb_build_object('estimate','optional'));
$$;
revoke execute on function goal_plan_compute(date,date,jsonb,jsonb),goal_plan_compare(date,date,jsonb,jsonb) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function goal_plan_compare(date,date,jsonb,jsonb) to moneybook_app;
 end if;
end $$;
