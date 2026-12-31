create table if not exists card_statement_estimates (
 account text not null references accounts, as_of date not null, statement_date date, statement_due date,
 statement_left numeric, unbilled numeric, unbilled_due date, verified boolean not null default false,
 primary key(account,as_of)
);
create or replace function category_for_date(p_category text,p_day date)
returns table(name text,group_name text)
language sql stable set search_path=public,pg_temp as $$
 select coalesce(v.name,c.name),coalesce(pv.name,pc.name,v.name,c.name)
 from categories c left join categories pc on pc.id=c.parent
 left join lateral (select name from category_versions where category=c.id and effective<=p_day order by effective desc limit 1) v on true
 left join lateral (select name from category_versions where category=pc.id and effective<=p_day order by effective desc limit 1) pv on true
 where c.id=p_category;
$$;
revoke all on card_statement_estimates from public;
revoke execute on function category_for_date(text,date) from public;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=role_name) then
   execute format('revoke all on public.card_statement_estimates from %I',role_name);
   execute format('revoke execute on function public.category_for_date(text,date) from %I',role_name);
  end if;
 end loop;
end $$;
