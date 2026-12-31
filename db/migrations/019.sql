-- Extend the asset icon catalogue without changing account identity or any postings.
alter table accounts drop constraint accounts_icon_key_check;
alter table accounts add constraint accounts_icon_key_check check (
 icon_key is null
 or icon_key in ('bank','wallet','cash','card','portfolio','circle','home','shield','star')
 or (kind='investment' and icon_key in ('stock','bond','fund','property'))
);
