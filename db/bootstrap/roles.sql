-- Run as the owner of a dedicated Moneybook database after npm run migrate.
-- Set connection identities and grant them group membership separately.
do $$
begin
 if not exists(select 1 from pg_roles where rolname='moneybook_app') then create role moneybook_app nologin;end if;
 if not exists(select 1 from pg_roles where rolname='moneybook_dot') then create role moneybook_dot nologin;end if;
end $$;
revoke create on schema public from public;
grant usage on schema public to moneybook_app,moneybook_dot;
grant select on account_balances,activity,postings,category_directory,journal_audit,
 annual_cap_progress,investment_returns to moneybook_app,moneybook_dot;
grant select on accounts,categories,category_versions,plans,budget_versions,snapshots,forecast_items,
 valuations,arisan_slots,workbook_imports,routine_rules,annual_caps,source_year_settings,owner_setting_versions to moneybook_app;
grant insert,update on accounts,categories,category_versions,plans,budget_versions,snapshots,
 forecast_items,valuations,arisan_slots,owner_setting_versions to moneybook_app;
grant usage on sequence forecast_items_id_seq to moneybook_app;
grant execute on function record_transaction(jsonb,text,text,bigint,integer),revise_category(text,text,text,boolean,date) to moneybook_app;
grant execute on function record_dot_transaction(jsonb,text,bigint,integer) to moneybook_dot;
grant execute on function routine_calendar(date,date),auto_forecast(date,date),forecast_balance(date,date,boolean) to moneybook_app;
grant select on card_statement_estimates,source_arisan_opening to moneybook_app;
grant execute on function category_for_date(text,date) to moneybook_app,moneybook_dot;
grant select on investment_cash_returns to moneybook_app,moneybook_dot;
grant select on source_forecast_days,journals to moneybook_app;
grant execute on function generated_obligations(date,date),auto_forecast(date,date) to moneybook_app;
grant execute on function source_routine_calendar(date,date),routine_calendar(date,date) to moneybook_app;
grant insert,update on source_year_settings to moneybook_app;
grant insert,update on annual_caps to moneybook_app;
grant select on receivable_overview to moneybook_app,moneybook_dot;
grant execute on function record_receivable(jsonb,text),update_receivable(text,date,boolean) to moneybook_app;
grant select on receivable_claims to moneybook_app;
grant execute on function forecast_match_valid(bigint,numeric,date,date) to moneybook_app;
grant execute on function revise_category_with_icon(text,text,text,boolean,date,text) to moneybook_app;
grant select on split_receipts,split_receipt_claims to moneybook_app;
grant execute on function record_split_receipt(jsonb,text) to moneybook_app;
grant execute on function routine_pace(date) to moneybook_app;
grant execute on function wealth_command(jsonb,text,date),wealth_report(date,date,text) to moneybook_app;
grant execute on function reconciliation_record(jsonb,date),reconciliation_report(text,date),reconciliation_correct(jsonb,date) to moneybook_app;
grant execute on function wealth_change(date,date,text) to moneybook_app;
grant execute on function goal_plan_settings(jsonb,date),goal_plan_report(date,date,jsonb) to moneybook_app;
grant execute on function wealth_evidence_history(text) to moneybook_app;
grant execute on function meals_budget_pool(),monthly_budget_pool(text,text) to moneybook_app;
grant execute on function meals_budget_pool() to moneybook_dot;
grant execute on function goal_plan_compare(date,date,jsonb,jsonb),reverse_goal_cash_transfer(jsonb,date) to moneybook_app;
