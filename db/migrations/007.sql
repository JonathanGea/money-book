create table if not exists category_versions (
 category text references categories, effective date not null, name text not null,
 archived boolean not null, primary key(category,effective)
);
insert into category_versions(category,effective,name,archived)
select id,date '0001-01-01',name,archived from categories on conflict do nothing;

create or replace function revise_category(p_id text,p_parent text,p_name text,p_archived boolean,p_from date)
returns text language plpgsql set search_path=pg_catalog,public,pg_temp as $$
begin
 if length(btrim(p_name))=0 then raise exception using errcode='22023',message='Enter a category name';end if;
 if p_parent=p_id then raise exception using errcode='22023',message='Category parent cannot be itself';end if;
 insert into categories(id,parent,name,archived) values(p_id,p_parent,p_name,p_archived) on conflict do nothing;
 insert into category_versions(category,effective,name,archived) values(p_id,p_from,p_name,p_archived);
 update categories c set name=v.name,archived=v.archived
 from (select name,archived from category_versions where category=p_id and effective<=(now() at time zone 'Asia/Jakarta')::date order by effective desc limit 1) v
 where c.id=p_id;
 return p_id;
end $$;

create or replace view category_directory as
 select c.id,c.parent,coalesce(v.name,c.name) name,coalesce(v.archived,c.archived) archived
 from categories c left join lateral (
  select name,archived from category_versions
  where category=c.id and effective<=(now() at time zone 'Asia/Jakarta')::date
  order by effective desc limit 1
 ) v on true;

alter function record_transaction(jsonb,text,text,bigint,integer) security definer;
alter function record_transaction(jsonb,text,text,bigint,integer) set search_path=pg_catalog,public,pg_temp;

create or replace function record_dot_transaction(p jsonb, ref text, target bigint default null, expected integer default null)
returns bigint language sql security definer set search_path=pg_catalog,public,pg_temp as $$
 select record_transaction(p,'dot',ref,target,expected);
$$;

revoke all on category_versions,category_directory from public;
revoke execute on function revise_category(text,text,text,boolean,date),
 record_dot_transaction(jsonb,text,bigint,integer) from public;

do $$
declare role_name text;
declare relation_names text[] := array[
 'accounts','categories','plans','journals','journal_audit','postings','account_balances','activity',
 'budget_versions','snapshots','forecast_items','valuations','investment_returns','arisan_slots',
 'workbook_imports','workbook_rows','routine_rules','annual_caps','source_year_settings',
 'owner_setting_versions','source_forecast_days','source_arisan_opening','annual_cap_progress',
 'category_versions','category_directory','schema_migrations'];
begin
 foreach role_name in array array['anon','authenticated','service_role'] loop
  if exists (select 1 from pg_roles where rolname=role_name) then
   execute format('revoke all on %s from %I',
     (select string_agg(format('public.%I',x),',') from unnest(relation_names) x),role_name);
   execute format('revoke execute on function
   public.record_transaction(jsonb,text,text,bigint,integer),public.record_dot_transaction(jsonb,text,bigint,integer),
   public.routine_calendar(date,date),public.auto_forecast(date,date),public.forecast_balance(date,date,boolean),
   public.revise_category(text,text,text,boolean,date) from %I',role_name);
  end if;
 end loop;
end $$;
