alter function routine_calendar(date,date) rename to source_routine_calendar;
create function routine_calendar(p_month date,p_asof date)
returns table(category text,name text,mode text,budget numeric,spent numeric,accrued numeric,safe numeric,due_date date,status text)
language sql stable set search_path=public,pg_temp as $$
with bounds as (
 select date_trunc('month',p_month)::date ms,(date_trunc('month',p_month)+interval '1 month')::date me
), versions as (
 select distinct on(v.category) v.*
 from budget_versions v cross join bounds b where v.effective<b.me
 order by v.category,v.effective desc
), costs as (
 select coalesce(nullif(a.details->>'pool',''),a.category) category,sum(a.spending) amount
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
revoke execute on function routine_calendar(date,date),source_routine_calendar(date,date) from public;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=role_name) then
   execute format('revoke execute on function public.routine_calendar(date,date),public.source_routine_calendar(date,date) from %I',role_name);
  end if;
 end loop;
end $$;
