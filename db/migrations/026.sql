-- Food Delivery is a posting category. Meals remains the allowance owner.
create function meals_budget_pool() returns text
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select case when exists(select 1 from categories where id='MEAL')
  or exists(select 1 from routine_rules where pool_id='MEAL')
  then 'MEAL' else 'meals' end
$$;
create function monthly_budget_pool(p_category text,p_source_pool text) returns text
language sql stable set search_path=pg_catalog,public,pg_temp as $$
 select case when p_category='FDLY' then meals_budget_pool() else coalesce(nullif(p_source_pool,''),p_category) end
$$;

create function seed_food_delivery() returns void
language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare parent_id text;
begin
 select parent into parent_id from categories where id=meals_budget_pool();
 if parent_id is null then
  select id into parent_id from categories where lower(name)='food & beverage' and parent is null
   order by id limit 1;
 end if;
 if parent_id is null then return;end if;
 insert into categories(id,name,parent,archived,icon_key) values('FDLY','Food Delivery',parent_id,false,'meal')
 on conflict(id) do update set parent=excluded.parent where categories.parent is null;
end $$;
select seed_food_delivery();
create function seed_food_delivery_on_category() returns trigger
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if new.id in ('MEAL','meals') or lower(new.name)='food & beverage' then perform seed_food_delivery();end if;
 return new;
end $$;
create trigger seed_food_delivery_after_category after insert on categories
 for each row execute function seed_food_delivery_on_category();

create function enforce_shared_meals_budget() returns trigger
language plpgsql set search_path=pg_catalog,public,pg_temp as $$
begin
 if new.category='FDLY' then
  raise exception using errcode='22023',message='Food Delivery shares the Meals allowance. Edit the Meals budget.';
 end if;
 return new;
end $$;
create trigger guard_food_delivery_budget before insert or update on budget_versions
 for each row execute function enforce_shared_meals_budget();

-- Imported routine budgets preserve each line and aggregate by the source pool.
create or replace function source_routine_calendar(p_month date,p_asof date)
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
 where r.category<>'FDLY' and r.effective<=b.starts and (r.expires is null or r.expires>=b.starts)
 group by 1,2
), costs as (
 select monthly_budget_pool(a.category,a.details->>'pool') category,sum(a.spending) amount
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


create or replace function routine_calendar(p_month date,p_asof date)
returns table(category text,name text,mode text,budget numeric,spent numeric,accrued numeric,safe numeric,due_date date,status text)
language sql stable set search_path=public,pg_temp as $$
with bounds as (
 select date_trunc('month',p_month)::date ms,(date_trunc('month',p_month)+interval '1 month')::date me
), versions as (
 select distinct on(v.category) v.*
 from budget_versions v cross join bounds b where v.category<>'FDLY' and v.effective<b.me
 order by v.category,v.effective desc
), costs as (
 select monthly_budget_pool(a.category,a.details->>'pool') category,sum(a.spending) amount
 from activity a cross join bounds b where a.on_date>=b.ms and a.on_date<b.me and a.on_date<=p_asof
 and a.plan is null and coalesce(a.details->>'scope','Monthly')='Monthly' group by 1
), remaining as (
 select v.category,c.name,v.mode,v.amount budget,coalesce(x.amount,0) spent,
 case when v.mode='daily' then round(v.amount*(
  select count(*) from generate_series(greatest(b.ms,v.effective),least(p_asof,b.me-1),interval '1 day') g(dx)
  where not exists(select 1 from plans e where e.kind='event' and e.pause_daily and not e.source_undated and g.dx::date between e.starts and e.ends)
 )/nullif(b.me-greatest(b.ms,v.effective),0),2) else 0 end accrued,
 case when v.mode='fixed' then min(r.due_date) end due_date
 from versions v join categories c on c.id=v.category left join costs x on x.category=v.category cross join bounds b
 left join source_routine_calendar(p_month,p_asof) r on r.category=v.category
 group by v.category,c.name,v.mode,v.amount,x.amount,b.ms,b.me,v.effective
)
select r.category,r.name,r.mode,r.budget,r.spent,r.accrued,
 case when r.mode='daily' then greatest(0,r.accrued-r.spent) else 0 end,
 r.due_date,
 case when r.spent>r.budget then 'Over budget'
      when r.mode='fixed' and r.spent>=r.budget then 'Paid'
      when r.mode='fixed' and r.due_date is not null and p_asof>=r.due_date then 'Overdue'
      when r.mode='fixed' then 'Upcoming'
      when r.mode='daily' and r.spent>r.accrued then 'Over pace'
      else 'On track' end
 from remaining r
union all
select r.* from source_routine_calendar(p_month,p_asof) r
 where not exists(select 1 from versions v where v.category=r.category)
order by 2;
$$;

-- The allowance curve uses the budget calendar's existing rule and version
-- semantics. It avoids joining and aggregating the journal for every chart day.
create or replace function routine_pace(p_month date)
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
 from budget_versions v cross join bounds b where v.category<>'FDLY' and v.effective<b.ends order by v.category,v.effective desc
), rates as (
 select coalesce(sum(r.unit_price),0) total
 from routine_rules r cross join bounds b
 where r.category<>'FDLY' and r.method='daily' and r.effective<=b.starts and (r.expires is null or r.expires>=b.starts)
  and not exists(select 1 from versions v where v.category=coalesce(nullif(r.pool_id,''),r.category))
)
select d.dt,
 (select total from rates)*(select count(*) from days k cross join bounds b
                               where k.eligible and k.dt between greatest(b.starts,b.tracking) and d.dt)
 + coalesce((select sum(round(v.amount*(select count(*) from days k where k.eligible and k.dt between v.first_day and d.dt)
    /nullif(v.ends-v.first_day,0),2)) from versions v where v.mode='daily'),0)
from days d order by d.dt;
$$;


create or replace view category_directory as
 select c.id,c.parent,coalesce(v.name,c.name) name,coalesce(v.archived,c.archived) archived,c.icon_key,
  case when c.id='FDLY' then meals_budget_pool() end budget_pool,
  case when c.id='FDLY' then 'daily' end budget_mode,
  case when c.id='FDLY' then 'monthly' end budget_period
 from categories c left join lateral (
  select name,archived from category_versions where category=c.id
  and effective<=(now() at time zone 'Asia/Jakarta')::date order by effective desc limit 1
 ) v on true;
revoke execute on function meals_budget_pool(),monthly_budget_pool(text,text),seed_food_delivery(),
 seed_food_delivery_on_category(),enforce_shared_meals_budget() from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function meals_budget_pool(),monthly_budget_pool(text,text) to moneybook_app;
 end if;
 if exists(select 1 from pg_roles where rolname='moneybook_dot') then
  grant execute on function meals_budget_pool() to moneybook_dot;
 end if;
end $$;
