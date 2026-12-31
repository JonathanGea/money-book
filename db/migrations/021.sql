-- The application can read/write managed data only through the owner-scoped API.
do $$
begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function wealth_command(jsonb,text,date),wealth_report(date,date,text),auto_forecast(date,date) to moneybook_app;
 end if;
end $$;
alter function auto_forecast(date,date) security definer;
