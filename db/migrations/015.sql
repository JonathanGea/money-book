-- Presentation metadata is independent of journal identity and dated balances.
alter table accounts add column icon_key text;
alter table categories add column icon_key text;
alter table plans add column icon_key text;

alter table accounts add check (icon_key is null or icon_key in ('bank','wallet','cash','card','portfolio','circle','home','shield','star'));
alter table categories add check (icon_key is null or icon_key in ('coffee','meal','cart','home','utility','transport','airplane','health','gift','shopping','shield','bank','wallet','cash','card','portfolio','circle','star','calendar','briefcase','heart','book','receipt','category'));
alter table plans add check (icon_key is null or icon_key in ('airplane','calendar','gift','star','home','health','transport','meal','heart','book','receipt'));

-- Return the current visual key alongside existing versioned names.
create or replace view category_directory as
 select c.id,c.parent,coalesce(v.name,c.name) name,coalesce(v.archived,c.archived) archived,c.icon_key
 from categories c left join lateral (
  select name,archived from category_versions where category=c.id
  and effective<=(now() at time zone 'Asia/Jakarta')::date order by effective desc limit 1
 ) v on true;

create or replace view account_balances as
 select a.id,a.name,a.kind,a.archived,a.credit_limit,
 coalesce(sum(p.delta) filter(where p.on_date <= (now() at time zone 'Asia/Jakarta')::date),0) balance,
 a.statement_day,a.due_day,a.icon_key
 from accounts a left join postings p on p.account=a.id where a.kind<>'system' group by a.id;

create function revise_category_with_icon(p_id text,p_parent text,p_name text,p_archived boolean,p_from date,p_icon text)
returns text language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare current_row record;
begin
 select * into current_row from category_directory where id=p_id;
 if not found or current_row.name is distinct from p_name or current_row.archived is distinct from p_archived then
  perform revise_category(p_id,p_parent,p_name,p_archived,p_from);
 end if;
 update categories set icon_key=p_icon where id=p_id;
 return p_id;
end $$;
revoke execute on function revise_category_with_icon(text,text,text,boolean,date,text) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function revise_category_with_icon(text,text,text,boolean,date,text) to moneybook_app;
 end if;
end $$;
