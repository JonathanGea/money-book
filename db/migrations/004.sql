create table if not exists workbook_imports (
 digest text primary key, imported_at timestamptz not null default now(),
 as_of date not null, opening_date date not null
);
create table if not exists workbook_rows (
 digest text not null references workbook_imports,
 tab text not null, row_number integer not null, cells jsonb not null,
 primary key(digest,tab,row_number)
);
create table if not exists routine_rules (
 source_id text not null, effective date not null, expires date,
 category text references categories, method text not null, unit text not null,
 quantity numeric not null, unit_price numeric not null, baseline numeric not null,
 due_day integer, pool_id text, essential_fraction numeric,
 primary key(source_id,effective), check(expires is null or expires>=effective)
);
create index if not exists routine_rules_period on routine_rules(effective,expires);
create table if not exists annual_caps (
 year integer not null, category text references categories, amount numeric not null check(amount>=0),
 target_date date, primary key(year,category)
);
create table if not exists source_year_settings (
 year integer primary key, salary numeric, payday integer, arisan_amount numeric,
 arisan_interval integer, arisan_first_month integer, arisan_last_month integer,
 arisan_day integer, investment_monthly numeric
);
create table if not exists owner_setting_versions (
 name text not null, effective date not null, value jsonb not null, primary key(name,effective)
);
create table if not exists source_forecast_days (
 digest text not null references workbook_imports, day date not null,
 actual_net numeric, salary numeric, extra numeric, routine numeric, events numeric,
 annual_reserve numeric, arisan_investment numeric, card_payments numeric,
 forecast_cash numeric, without_extra numeric, planned_cash numeric, primary key(digest,day)
);
create table if not exists source_arisan_opening (
 account text primary key references accounts, rounds integer,
 paid numeric not null, received numeric not null, slots integer, payouts integer
);
alter table plans add column if not exists source_payment_date date;
alter table plans add column if not exists source_annual_category text;
alter table plans add column if not exists source_undated boolean not null default false;
alter table forecast_items add column if not exists source_ref text unique;
revoke all on workbook_imports,workbook_rows,routine_rules,annual_caps,source_year_settings,
 owner_setting_versions,source_forecast_days,source_arisan_opening from public;
