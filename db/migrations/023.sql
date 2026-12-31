create function wealth_change(p_start date,p_end date,p_basis text) returns jsonb
language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
with opening as (select wealth_report(p_start-1,null,null) report),
 closing as (select wealth_report(p_end,null,null) report),
 period as (
  select
   coalesce(sum(earnings) filter(where kind not in ('dividend','interest')),0) earned,
   coalesce(sum(earnings) filter(where kind in ('dividend','interest')),0) portfolio_income,
   -coalesce(sum(spending),0) consumption,
   coalesce(sum(amount-(details->>'cost_basis')::numeric) filter(where kind='investment_sell'),0) realized,
   coalesce(sum(case when credit='equity' then amount when debit='equity' then -amount end)
    filter(where kind='opening' and details->>'capital_flow'='actual'),0) external_capital,
   coalesce(sum(case when credit='equity' then amount when debit='equity' then -amount end)
    filter(where kind='opening' and details->>'capital_flow' is distinct from 'actual'),0) opening_adjustments,
   -coalesce(sum(amount) filter(where debit in ('receivable-loss','wealth-loss')),0) write_offs
  from activity where on_date between p_start and p_end
), holdings as (
 select (select coalesce(sum(unrealized),0) from wealth_holdings(p_start-1)) start_unrealized,
        (select coalesce(sum(unrealized),0) from wealth_holdings(p_end)) end_unrealized
), figures as (
 select (o.report->'netWorth'->>p_basis)::numeric opening_value,
  (c.report->'netWorth'->>p_basis)::numeric closing_value,
  (o.report->'netWorth'->>'provisional')::boolean or (c.report->'netWorth'->>'provisional')::boolean missing,
  case when p_basis='conservative' then
   (o.report->'netWorth'->>'atRisk')::numeric-(c.report->'netWorth'->>'atRisk')::numeric else 0 end risk,
  end_unrealized-start_unrealized market, period.*
 from opening o cross join closing c cross join period cross join holdings
), total as (
 select *, closing_value-opening_value-earned-external_capital-opening_adjustments-consumption-portfolio_income-realized-market-write_offs-risk residual
 from figures
)
select jsonb_build_object('start',p_start,'end',p_end,'openingDate',p_start-1,'basis',p_basis,
 'opening',opening_value::text,'closing',closing_value::text,'change',(closing_value-opening_value)::text,
 'provisional',missing or residual<>0,'missingValuationsOrTerms',missing,'residual',residual::text,
 'components',jsonb_build_object('earnedIncome',earned::text,'externalCapital',external_capital::text,'openingAdjustments',opening_adjustments::text,
  'consumption',consumption::text,'netPortfolioIncome',portfolio_income::text,'realizedPnL',realized::text,
  'unrealizedChange',market::text,'writeOffs',write_offs::text,'riskReclassification',risk::text))
from total;
$$;
revoke execute on function wealth_change(date,date,text) from public;
do $$ begin
 if exists(select 1 from pg_roles where rolname='moneybook_app') then
  grant execute on function wealth_change(date,date,text) to moneybook_app;
 end if;
end $$;
