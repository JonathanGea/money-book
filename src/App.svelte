<script lang="ts">
 import Bridge from './Bridge.svelte';
 import Plan from './Plan.svelte';
 import Reconcile from './Reconcile.svelte';
 import {planReport} from './plan-report';
 import {onMount,tick as renderTick} from 'svelte';
 import Guide from './Guide.svelte';
 import SpendingPace from './SpendingPace.svelte';
 import LineChart from './LineChart.svelte';
 import PeriodPicker from './PeriodPicker.svelte';
 import Wealth from './Wealth.svelte';
 import Icon from './Icon.svelte';
 import IconPicker from './IconPicker.svelte';
 import ReceiptSplit from './ReceiptSplit.svelte';
 import type {ReceiptDraft} from './receipt-math';
 import {categoryIcon,accountIcon,planIcon,permitsIcon} from './icon-catalog';
 import NataState from './NataState.svelte';
 import PocketArt from './PocketArt.svelte';
 import Choice from './Choice.svelte';
 import AmountVisibility from './AmountVisibility.svelte';
 import AmountKeypad from './AmountKeypad.svelte';
 import ActivityFilters from './ActivityFilters.svelte';
 import PocketMark from './PocketMark.svelte';
 import {readTheme,selectTheme,themeNames,palettes} from './theme.ts';
 import type {ThemeName} from './theme.ts';
 let theme:ThemeName=readTheme();

 let rail=localStorage.getItem('moneybook.rail')==='compact';
 function toggleRail(){rail=!rail;localStorage.setItem('moneybook.rail',rail?'compact':'full')}

 let selectedTransactionId:string|null=null;
 let selectedTransaction:any;
 $: selectedTransaction=tx.find(item=>String(item.id)===selectedTransactionId);
 let overviewRequest=0, activityRequest=0, matchesRequest=0, receiptRequest=0;
 let receiptPending=false;
 let receiptDraft:ReceiptDraft|null=null,receipts:any[]=[],receiptError='';
 let moreOpen=false;
 let moreSheet:HTMLDialogElement,moreFocus:HTMLElement|null=null;
 const savedScroll=new Map<string,number>();
 let filters:ActivityFilters;
 let activityLoading=false, activityError='', toast='', toastTimer:number;
 let historyRange=Number(localStorage.getItem('moneybook.historyRange')||3);
 let placement='', draftKey='', initialEntry='', focusReturn:HTMLElement|null=null, unlockScroll:(()=>void)|null=null;
 let matches:{value:string,label:string}[]=[], matchesStatus='';
 const drafts=new Map<string,any>();
 const directMobileRoutes=['Overview','Transactions','Dashboard'];
 const reportPages=['Overview','Dashboard','Monthly Budget'];
 const receivableTitles:Record<string,string>={lend:'Record loan',split:'Split expense',opening:'Opening receivable',collect:'Collect payment',write_off:'Write off receivable'};
 let pocketMood:'caution'|'on-track'|'planning'='planning';
 const navIcons:Record<string,string>={Overview:'home',Dashboard:'reports',Transactions:'transactions',Accounts:'accounts',
  Receivables:'receivables','Monthly Budget':'budget','Annual Budget':'calendar',Events:'calendar',Wealth:'wealth','Savings Goals':'shield','Savings Circle':'circle',Forecast:'forecast',Settings:'settings',Guide:'guide'};

 const nav=['Overview','Dashboard','Transactions','Accounts','Receivables','Monthly Budget','Annual Budget','Events','Wealth','Savings Goals','Savings Circle','Forecast','Settings','Guide'];
 const workspaceGroups=[
  {label:'Workspace',items:['Overview','Dashboard','Transactions','Accounts','Receivables']},
  {label:'Planning',items:['Monthly Budget','Annual Budget','Events','Wealth','Savings Goals','Savings Circle','Forecast']},
  {label:'Management',items:['Settings','Guide']}
 ];
 const kinds=['expense','income','transfer','card_payment','refund','reimbursement','investment_buy','investment_sell','dividend','interest','fee','tax','arisan_contribution','arisan_payout'];
 const out=['expense','fee','tax','transfer','card_payment','investment_buy','investment_sell','arisan_contribution','arisan_payout'];
 const both=['transfer','card_payment','investment_buy','investment_sell','arisan_contribution','arisan_payout'];
 const spend=['expense','fee','tax','refund','reimbursement'];
 let page='Overview', state:any, tx:any[] = [], month='', error='', formError='', saving=false, dialog:HTMLDialogElement, editing:any, entry:any={}, form='', offset=0, more=false, extra=false;
 let categoryQuery='', breakdown=false, selectedAccount='', accountSheet:HTMLDialogElement;
 const amountScopes=['Overview','Accounts','Wealth'] as const;
 type AmountScope=(typeof amountScopes)[number];
 const amountMask='Rp ••••••';
 const amountKey=(scope:AmountScope)=>'moneybook.hideAmounts.'+scope;
 let hiddenAmounts=Object.fromEntries(amountScopes.map(scope=>[scope,localStorage.getItem(amountKey(scope))==='1']));
 function toggleAmounts(scope:AmountScope){
  const hidden=!hiddenAmounts[scope];
  hiddenAmounts={...hiddenAmounts,[scope]:hidden};
  localStorage.setItem(amountKey(scope),hidden?'1':'0');
 }
 function displayMoney(value:unknown,hidden:boolean){
  return value==null?'Unknown':hidden?amountMask:money(value);
 }
 $: amountScope=amountScopes.find(scope=>scope===page);
 $: homeMoney=(value:unknown)=>displayMoney(value,hiddenAmounts.Overview);
 $: accountMoney=(value:unknown)=>displayMoney(value,hiddenAmounts.Accounts);
 $: wealthMoney=(value:unknown)=>displayMoney(value,hiddenAmounts.Wealth);
 $: maskedAccountEdit=form==='Account'&&entry.kind==='credit'&&entry.credit_limit!=null&&!!editing&&!!amountScope&&hiddenAmounts[amountScope];

 const checkable=(a:any)=>['cash','bank','wallet','credit','investment'].includes(a.kind);
 async function accountDetail(id:string){
  selectedAccount=id;
  await renderTick();
  lockPage();accountSheet.showModal();
  accountSheet.querySelector('h2')?.focus({preventScroll:true});
 }
 function closeAccount(){
  accountSheet.close();unlockScroll?.();unlockScroll=null;selectedAccount='';
 }
 async function latestCheck(id:string,_state:any){
  const r=await api('reconciliation/'+encodeURIComponent(id));
  return r.observations[0];
 }
 const shortDate=new Intl.DateTimeFormat('en-GB',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'});
 function dateText(day:string){return day?shortDate.format(new Date(day.slice(0,10)+'T00:00Z')):'Date pending'}
 const groups=[
  {title:'Cash & wallets',types:['bank','cash','wallet']},
  {title:'Credit cards',types:['credit']},
  {title:'Investments & savings',types:['investment','arisan']}
 ];
 function showAllActivity(){appliedFilters={...emptyFilters};go('Transactions')}
 function showHistory(key:'account'|'plan',value:string){
  appliedFilters={...emptyFilters,[key]:value};go('Transactions');
 }
 function chooseForecastYear(data:any){
  const year=data.today.slice(0,4);
  const pending=[...data.forecast,...(data.generatedForecast??[])].filter(item=>!item.settlement_valid&&!item.optional&&item.day>data.today);
  return !pending.some(row=>row.day.startsWith(year))&&pending.some(row=>row.day.startsWith(String(+year+1)))?String(+year+1):year;
 }
 let forecastYear='';
 let snapshotDates:string[]=[];
 let snapshotReadOnly=false;
 const cutoffKey='moneybook.previewCutoff.v2';
 let cutoff=sessionStorage.getItem(cutoffKey)??'';
 function switchCutoff(day:string){
  if(!snapshotDates.includes(day)||day===state.today)return;
  sessionStorage.setItem(cutoffKey,day);
  location.reload();
 }
 let forecastView='Projection';
 const emptyFilters={search:'',from:'',to:'',account:'',category:'',plan:''};
 let appliedFilters={...emptyFilters};
 const activityDay=new Intl.DateTimeFormat('en-GB',{weekday:'short',day:'numeric',month:'short',year:'numeric',timeZone:'UTC'});
 function filterActivity(values:typeof emptyFilters){
  appliedFilters=values;offset=0;list(true);
 }
 async function toggleTransaction(id:string|null){
  const previous=selectedTransactionId;
  selectedTransactionId=id===previous?null:id;
  await renderTick();
  if(!selectedTransactionId){
   document.getElementById('row-'+previous)?.closest('button')?.focus({preventScroll:true});
   return;
  }
  const detail=document.querySelector<HTMLElement>('.ledger-feed .inline-detail');
  if(detail?.offsetHeight)detail.scrollIntoView({block:'nearest',behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'});
 }
 function activityPage(delta:number){
  offset=Math.max(0,offset+delta);list(true);
  window.scrollTo({top:0,behavior:'instant'});
  document.querySelector<HTMLElement>('.ledger-feed')?.focus({preventScroll:true});
 }
 function groupDays(rows:typeof tx){
  const days=new Map<string,typeof tx>();
  for(const row of rows){
   const group=days.get(row.day);
   if(group)group.push(row);
   else days.set(row.day,[row]);
  }
  return [...days];
 }
 function journalRow(t:any,data:any){
  const credit=data.accounts.find((a:any)=>a.id===t.credit);
  const debit=data.accounts.find((a:any)=>a.id===t.debit);
  const category=t.category_name??data.categories.find((c:any)=>c.id===t.category)?.name;
  const type=label(t.details?.action??t.kind);
  const inflow=amount(t.earnings)>0n||amount(t.spending)<0n;
  const icon=t.category?categoryGlyph(t.category,data):t.kind==='transfer'?'transactions':accountIcon(debit??credit);
  return {
   title:t.note||type,category:category??type,icon,
   account:[credit?.name,debit?.name].filter(Boolean).join(' → '),
   inflow,display:(amount(t.spending)>0n?'−':inflow?'+':'')+money(t.amount)
  };
 }
 const label=(value:string)=>value.replaceAll('_',' ').replace(/^./,v=>v.toUpperCase());
 const idr=new Intl.NumberFormat('id-ID');
 const money=(value:unknown)=>formatIdr(value,2);
 const optionsFor=(items:any[])=>items.map(item=>({value:item.id,label:item.name,icon:item.kind==='event'||item.kind==='annual'?planIcon(item):item.kind?accountIcon(item):undefined}));
 const option=(value:string,label:string)=>({value,label});
 function categoryGlyph(id:string,data:any){
  const cat=data?.categories.find((item:any)=>item.id===id);
  return categoryIcon(cat,data?.categories.find((item:any)=>item.id===cat?.parent));
 }
 const accountsFor=(data:any)=>optionsFor(data.accounts.filter((a:any)=>!a.archived&&a.kind!=='receivable'));
 const categoriesFor=(data:any)=>data.categories.filter((c:any)=>!c.archived).map((c:any)=>
  ({...option(c.id,c.parent?(data.categories.find((p:any)=>p.id===c.parent)?.name??'')+' / '+c.name:c.name),icon:categoryGlyph(c.id,data)}));
 const budgetMethods=[
  {value:'daily',label:'Daily pace',help:'Jatah bertambah sepanjang bulan.'},
  {value:'fixed',label:'Fixed bill',help:'Pantau tagihan dan jatuh tempo.'},
  {value:'flexible',label:'Flexible',help:'Pakai batas bulanan sesuai kebutuhan.'}
 ];
 const byKind=(ks:string[])=>state?.accounts.filter((a:any)=>ks.includes(a.kind))??[];
 const SCALE=1000000000000n;
 function amount(value:unknown):bigint{
  const match=/^(-?)([0-9]+)(?:\.([0-9]+))?$/.exec(String(value??'0'));
  if(!match)throw Error('Expected a decimal amount');
  const fraction=match[3]??'';
  const rounded=fraction.length>12&&fraction[12]>='5'?1n:0n;
  const total=BigInt(match[2])*SCALE+BigInt(fraction.slice(0,12).padEnd(12,'0'))+rounded;
  return match[1]?-total:total;
 }
 function exact(value:bigint){
  const absolute=value<0n?-value:value;
  return (value<0n?'-':'')+absolute/SCALE+'.'+String(absolute%SCALE).padStart(12,'0');
 }
 const sum=(ys:any[],key:string)=>ys.reduce<bigint>((n,y)=>n+amount(y[key]),0n);
 $: routineTotal=sum(state?.budgets??[],'amount');
 $: routineSpent=sum(state?.budgets??[],'spent');
 $: routineRemaining=routineTotal-routineSpent;
 const pct=(a:any,b:any)=>Number(b)>0?Math.max(0,Math.min(100,Number(a)/Number(b)*100)):0;
 const setting=(s:any,name:string,fallback:number)=>Number(s?.settings?.find((x:any)=>x.name===name)?.value??fallback);
 function budgetStatus(b:any,data:any){
  const spent=amount(b.spent),target=amount(b.amount);
  if(target===0n)return spent>0n?'Overspent':'Not set';
  if(spent>target)return 'Overspent';
  if(b.mode==='fixed')return b.status;
  if(b.mode==='daily'&&b.status==='Paused')return 'Paused for event';
  if(b.mode==='daily'&&spent>amount(b.accrued))return 'Over pace';
  if(Number(b.spent)>=Number(b.amount)*setting(data,'Critical Threshold',.9))return 'Near limit';
  if(Number(b.spent)>=Number(b.amount)*setting(data,'Warning Threshold',.7))return 'Approaching limit';
  return 'On track';
 }
 function budgetTone(b:any,data:any){
  const status=budgetStatus(b,data);
  if(status==='Overspent'||status==='Overdue')return 'danger';
  if(status==='Over pace'||status==='Approaching limit'||status==='Near limit')return 'warning';
  return 'positive';
 }
 $: cash=state?balanceFor(state.accounts,['bank','cash','wallet']):0n;
 $: debt=state?balanceFor(state.accounts,['credit']):0n;
 let horizon=localStorage.getItem('moneybook.horizon')??'';
 let selectedBudget='';
 let horizonError='';
 async function updateHorizon(){
  try{
   const query=new URLSearchParams();
   if(horizon)query.set('horizon',horizon);
   if(selectedBudget)query.set('budgetCategory',selectedBudget);
   const report=await api('wealth?'+query);
   state.wealth=report;
   localStorage.setItem('moneybook.horizon',horizon);
   horizonError='';
  }catch(e){horizonError=(e as Error).message}
 }
 $: net=state?amount(state.wealth.netWorth.conservative):0n;
 $: projected=forecast(state,extra,cash,forecastYear);
 function formatIdr(value:unknown,decimals:0|2){
  const numeric=typeof value==='number'&&String(value).includes('e')?value.toFixed(12):value;
  const scaled=amount(numeric), absolute=scaled<0n?-scaled:scaled;
  const factor=decimals===2?100n:1n;
  const rounded=(absolute*factor+SCALE/2n)/SCALE;
  const fraction=decimals===2?String(rounded%factor).padStart(2,'0').replace(/0+$/,''):'';
  return 'Rp '+(scaled<0n&&rounded>0n?'-':'')+idr.format(rounded/factor)+(fraction?','+fraction:'');
 }
 const whole=(value:unknown)=>formatIdr(value,0);
 const compare=(current:any,prior:any,count:any)=>Number(count)>0&&Number(prior)>0?
   new Intl.NumberFormat('en',{style:'percent',maximumFractionDigits:0,signDisplay:'exceptZero'}).format((Number(current)-Number(prior))/Number(prior)):'—';
 const monthLabel=(value:string,full=false)=>new Intl.DateTimeFormat('en',{month:full?'long':'short',...(full?{year:'numeric'}:{}),timeZone:'UTC'}).format(new Date(value+'-01T00:00:00Z'));
 let selectedBar='';
 let series:any[]=[];
 let tick=1;
 $: series=state?seriesFor(month,state.trend).slice(-historyRange).filter(p=>!state.tracking||p.month>=state.tracking.slice(0,7)).filter(p=>p.month<=state.today.slice(0,7)):[];
 function setHistoryRange(value:number){historyRange=value;selectedBar='';localStorage.setItem('moneybook.historyRange',String(value))}
 function scrubBars(event:PointerEvent){
  if(event.pointerType!=='touch'||!event.buttons)return;
  const bar=document.elementFromPoint(event.clientX,event.clientY)?.closest<HTMLElement>('[data-chart-month]');
  if(bar?.dataset.chartMonth)selectedBar=bar.dataset.chartMonth;
 }

 $: tick=scaleFor(series);
 $: selectedPoint=series.find(point=>point.month===(selectedBar||month));
 $: portfolio=amount(state?.wealth?.portfolio.currentValue??'0');
 $: otherAssets=state?valueFor(state.accounts,state.valuations,['arisan']):0n;
 $: budgetUsed=state?sum(state.budgets,'spent'):0n;
 $: budgetLimit=state?sum(state.budgets,'amount'):0n;
 $: availableDaily=state?sum(state.budgets,'safe'):0n;
 $: flowMonth=selectedBar||month;
 $: flow=series.find(p=>p.month===flowMonth);
 $: monthSavings=flow&&Number(flow.earnings)>0?
   new Intl.NumberFormat('en',{style:'percent',maximumFractionDigits:1}).format((Number(flow.earnings)-Number(flow.spending))/Number(flow.earnings)):'—';
 $: cashFloor=setting(state,'Minimum Cash Floor (Rp)',0);
 $: dueReceivables=state?sum(state.receivables??[],'outstanding'):0n;
 $: pocketMood=availableDaily===0n&&budgetLimit>0n?'caution':availableDaily>0n?'on-track':'planning';

 $: staleValuations=state?(state.valuations??[]).filter((v:any)=>!v.verified||(Date.parse(state.today)-Date.parse(v.day))/86400000>setting(state,'Valuation Max Age (days)',31)).length:0;
 function valueFor(accounts:any[],valuations:any[],kinds:string[]){
  return accounts.filter(a=>kinds.includes(a.kind)).reduce<bigint>((value,a)=>value+amount(valuations?.find(v=>v.account===a.id)?.value??a.balance),0n);
 }
 function seriesFor(period:string,points:any[]){
  if(!period)return [];
  const [year,m]=period.split('-').map(Number);
  return Array.from({length:12},(_,i)=>{
   const key=new Date(Date.UTC(year,m-12+i,1)).toISOString().slice(0,7);
   return points.find(p=>p.month===key)??{month:key,earnings:0,spending:0,empty:true};
  });
 }
 function scaleFor(points:any[]){
  const high=Math.max(1,...points.flatMap(p=>[Number(p.earnings),Number(p.spending)]))/4;
  const base=10**Math.floor(Math.log10(high));
  return ([1,2,2.5,5,10].find(x=>x*base>=high)??10)*base;
 }
 function shiftMonth(delta:number){
  if(!month)return;
  const [year,m]=month.split('-').map(Number);
  month=new Date(Date.UTC(year,m-1+delta,1)).toISOString().slice(0,7);
  selectedBar='';
  load();
 }
 $: dailyBudget=state?sum(state.budgets.filter((b:any)=>b.mode==='daily'),'amount'):0n;
 const formatPace=(value:bigint)=>money(exact(value));
 $: paceChart=buildPace(state,month);
 const forecastDate=(x:number,today:string)=>new Intl.DateTimeFormat('en',{month:'short',day:'numeric',year:'numeric',timeZone:'UTC'}).format(new Date(Date.parse(today)+x*86400000));

 $: forecastHorizon=snapshotDates.at(-1)?.slice(0,4)||(state?(Number(state.today.slice(0,4))+(Number(state.today.slice(5,7))>=11?1:0)).toString():'');
 $: dashForecast=dashboardForecast(state,cash,forecastHorizon);
 $: projectionChart=dashboardForecast(state,cash,forecastYear);
 $: plans=state?.plans.filter((p:any)=>p.kind===(page==='Events'?'event':'annual'))??[];
 $: investmentAccounts=state?.accounts.filter((a:any)=>a.kind==='investment')??[];
 $: savingsAccounts=state?.accounts.filter((a:any)=>a.kind==='arisan')??[];
 $: unmarked=investmentAccounts.filter((a:any)=>!state.valuations?.some((v:any)=>v.account===a.id));
 $: pinned=state?.budgets?.filter((b:any)=>/^(coffee|meals)$/i.test(b.name))??[];
 $: receivableGroups=Object.values(Object.groupBy<any,string>(state?.receivables??[],(claim:any)=>claim.person)).filter((group):group is any[]=>Array.isArray(group));
 $: urgent=state?.budgets?.filter((b:any)=>['Overspent','Overdue','Over pace'].includes(budgetStatus(b,state))).slice(0,3)??[];
 $: nextBills=state?[...(state.generatedForecast??[]),...(state.forecast??[])].filter(x=>Number(x.amount)<0&&!x.optional&&!x.settlement_valid&&x.day>=state.today&&(!x.ref||!String(x.ref).startsWith('routine-day:'))).sort((a,b)=>a.day.localeCompare(b.day)).slice(0,3):[];
 function filterMonth(period:string){
  const [year,m]=period.split('-').map(Number);
  const end=new Date(Date.UTC(year,m,0)).toISOString().slice(0,10);
  appliedFilters={search:'',from:period+'-01',to:end,account:'',category:'',plan:''};
  go('Transactions');
 }
 function buildPace(s:any,period:string){
  if(!s||!period||s.selected!==period||s.tracking?.slice(0,7)>period||period>s.today.slice(0,7))return null;
  const [year,monthNumber]=period.split('-').map(Number);
  const days=new Date(Date.UTC(year,monthNumber,0)).getUTCDate();
  const first=s.tracking?.slice(0,7)===period?Number(s.tracking.slice(8,10)):1;
  const last=period===s.today.slice(0,7)?Number(s.today.slice(8,10)):days;
  const plan=(s.budgetPace??[]).map((p:any)=>({day:Number(p.day.slice(8,10)),allowance:amount(p.accrued)}));
  const allowance=new Map<number,bigint>(plan.map((p:any)=>[p.day,p.allowance]));
  const entries=new Map<number,bigint>((s.dailySpent??[]).map((r:any)=>[Number(r.day.slice(8,10)),amount(r.amount)]));
  if(first>last||(!s.tracking&&!entries.size))return null;
  let total=0n;
  const points=Array.from({length:last-first+1},(_,index)=>{
   const day=first+index,change=entries.get(day)??0n;
   total+=change;
   return {day,total,change,allowance:allowance.get(day)??null};
  });
  return {days,points,plan};
 }
 function dashboardForecast(s:any,current:bigint,year:string){
  if(!s||!year)return null;
  const base=forecast(s,false,current,year),plus=forecast(s,true,current,year);
  if(!base.points.length&&!plus.points.length)return null;
  const start=Date.parse(s.today),end=Date.parse(year+'-12-31');
  const x=(day:string)=>Math.round((Date.parse(day)-start)/86400000);
  const max=Math.max(1,x(year+'-12-31'));
  const point=(x:number,v:bigint)=>({x,y:Number(exact(v)),display:money(exact(v))});
  const values=(p:typeof base)=>[point(0,current),...p.points.map(v=>point(x(v.day),v.running)),point(max,p.running)];
  const labels=(max<4?[1]:[.34,.67,1]).map(frac=>{
   const days=Math.round(max*frac);
   return {x:days,label:new Intl.DateTimeFormat('en',{month:'short',day:'numeric',timeZone:'UTC'}).format(new Date(Math.min(end,start+days*86400000)))};
  });
  if(s.snapshot)labels.unshift({x:0,label:new Intl.DateTimeFormat('en',{month:'short',day:'numeric',timeZone:'UTC'}).format(start)});
  return {base,plus,max,labels,lines:[
   {label:'With optional items',color:'var(--chart-optional)',dashed:true,values:values(plus)},
   {label:'Baseline',color:'var(--chart-actual)',values:values(base)}
  ]};
 }
 function balanceFor(accounts:any[],ks:string[]){return sum(accounts.filter(a=>ks.includes(a.kind)),'balance')}
 function forecast(s:any,include:boolean,start:bigint,year:string){
  const days=new Map<string,bigint>();
  const receivableEstimates=(s?.receivables??[]).filter((r:any)=>r.forecast&&r.due_day&&Number(r.outstanding)>0)
   .map((r:any)=>({day:r.due_day,amount:r.outstanding,optional:true}));
  for(const item of [...(s?.forecast??[]),...(s?.generatedForecast??[]),...receivableEstimates].sort((a,b)=>a.day.localeCompare(b.day))) if(!item.settlement_valid&&item.day>s.today&&item.day.slice(0,4)<=year&&(include||!item.optional)) days.set(item.day,(days.get(item.day)??0n)+amount(item.amount));
  let running=start, low=start, lowDay=s?.today;
  const points=Array.from(days,([day,delta])=>{running+=delta;if(running<low){low=running;lowDay=day}return {day,delta,running}});
  return {points,running,low,lowDay};
 }
 async function api(path:string,body?:any){
  if(snapshotReadOnly&&body!==undefined&&!['goals/plan/compare','goals/plan/what-if'].includes(path)){
   throw Error('Pilih tanggal terbaru untuk menyimpan perubahan.');
  }
  const headers=new Headers();
  if(cutoff)headers.set('X-Moneybook-As-Of',cutoff);
  if(body!==undefined)headers.set('Content-Type','application/json');
  const r=await fetch('/api/'+path,{headers,...(body===undefined?{}:{method:'POST',body:JSON.stringify(body)})});
  if(path.startsWith('overview?')&&r.ok){
   snapshotDates=r.headers.get('X-Moneybook-Dates')?.split(',')??[];
   snapshotReadOnly=r.headers.get('X-Moneybook-Read-Only')==='true';
  }
  const data=await r.json();if(!r.ok||data.error)throw Error(data.error??'Request failed');return data;
 }
 async function load(){
  const request=++overviewRequest;
  error='';
  try{
   const result=await api('overview?month='+month);
   if(request!==overviewRequest)return;
   result.snapshot=snapshotReadOnly;
   state=result;month=result.selected;receiptPending=false;
   if(page==='Split receipt'&&!receiptDraft)receiptDraft=newReceipt(state);
   if(horizon&&horizon<result.today){horizon='';localStorage.removeItem('moneybook.horizon')}
   if(horizon||selectedBudget)await updateHorizon();
   forecastYear||=snapshotDates.at(-1)?.slice(0,4)??chooseForecastYear(result);
   await list();
   if(page==='Receivables')loadReceipts();
  }catch(e){if(request===overviewRequest)error=(e as Error).message}
 }
 async function list(reset=false){
  const request=++activityRequest;
  activityLoading=true;activityError='';
  if(reset){tx=[];more=false;selectedTransactionId=null}
  try{
   const visible=page==='Transactions'?appliedFilters:{};
   const data=await api('transactions?'+new URLSearchParams({...visible,offset:String(page==='Transactions'?offset:0)}));
   if(request!==activityRequest)return;
   more=data.length>50;tx=data.slice(0,50);
  }catch(e){if(request===activityRequest){tx=[];more=false;activityError=(e as Error).message}}
  finally{if(request===activityRequest)activityLoading=false}
 }
 function newReceipt(data:any):ReceiptDraft{
  return {merchant:'',date:data?.today??'',account:data?.accounts.find((a:any)=>a.name==='BCA Bank')?.id??'',category:'',plan:'',due:'',
   subtotal:'',tax:'0',service:'0',discount:'0',total:'',people:[''],shares:['0','0'],items:[],method:'equal'};
 }
 async function loadReceipts(){
  const request=++receiptRequest;
  receiptError='';
  try{
   const result=await api('split-receipts');
   if(request===receiptRequest)receipts=result;
  }catch(e){if(request===receiptRequest)receiptError=(e as Error).message}
 }
 function editReceipt(bill:any){
  const p=bill.payload;
  const fees=amount(p.tax)+amount(p.service)-amount(p.discount);
  receiptDraft={...newReceipt(state),...p,people:p.people.map((x:any)=>x.person),replaces:bill.id,
   shares:p.bases??(fees===0n?[p.own,...p.people.map((x:any)=>x.amount)]:[]),method:p.method??'custom'};
  go('Split receipt');
 }
 async function receiptSaved(){
  receiptPending=true;receiptDraft=null;
  go('Receivables');
  notify('Split receipt recorded');
  await load();
 }
 async function openMore(){
  if(placement)await closeEditor();
  moreFocus=document.activeElement as HTMLElement;
  lockPage();moreSheet.showModal();moreOpen=true;
  moreSheet.querySelector('h2')?.focus({preventScroll:true});
  history.pushState({moneybookMore:true},'',location.href);
 }
 async function closeMore(useHistory=true){
  if(!moreSheet?.open)return;
  moreSheet.close();moreOpen=false;unlockScroll?.();unlockScroll=null;
  if(useHistory&&history.state?.moneybookMore)history.back();
  await renderTick();moreFocus?.focus({preventScroll:true});
 }
 function chooseMore(next:string){
  closeMore(false);
  history.replaceState(null,'','#'+encodeURIComponent(next));
  go(next,false);
 }
 function routeFromUrl(){
  return [...nav,'More','Split receipt'].find(item=>encodeURIComponent(item)===location.hash.slice(1))??'Overview';
 }
 function go(next:string,navigate=true,restore=false){
  if(placement&&saving)return;
  if(selectedAccount)closeAccount();
  breakdown=false;
  if(next!==page)savedScroll.set(page,scrollY);
  if(next==='Split receipt'&&!receiptDraft&&state)receiptDraft=newReceipt(state);
  if(placement)closeEditor();
  page=next;offset=0;selectedBar='';list(true);
  if(next==='Receivables')loadReceipts();
  if(navigate&&routeFromUrl()!==next)history.pushState(null,'','#'+encodeURIComponent(next));
  renderTick().then(()=>window.scrollTo({top:restore?savedScroll.get(next)??0:0,behavior:'instant'}));
 }
 function notify(message:string){
  toast=message;clearTimeout(toastTimer);toastTimer=window.setTimeout(()=>toast='',4200);
 }
 function lockPage(){
  const body=document.body, y=window.scrollY;
  const styles={position:body.style.position,top:body.style.top,width:body.style.width,overflow:body.style.overflow};
  Object.assign(body.style,{position:'fixed',top:-y+'px',width:'100%',overflow:'hidden'});
  unlockScroll=()=>{Object.assign(body.style,styles);window.scrollTo(0,y)};
 }
 async function closeEditor(saved=false){
  if(saving&&!saved)return;
  if(saved||form==='Category')drafts.delete(draftKey);
  else if(JSON.stringify(entry)!==initialEntry){drafts.set(draftKey,{...entry});notify('Draft kept on this page')}
  const trigger=focusReturn;
  if(dialog?.open)dialog.close();
  unlockScroll?.();unlockScroll=null;
  placement='';++matchesRequest;
  await renderTick();trigger?.focus({preventScroll:true});
 }
 async function findMatches(){
  const request=++matchesRequest;
  const {date,amount,id}=entry;
  matches=[];matchesStatus='Checking ledger…';
  if(!date||!amount){matchesStatus='Choose a date and enter the signed amount first.';return}
  try{
   const items=await api('forecast-matches?'+new URLSearchParams({date,amount,id:id??''}));
   if(request!==matchesRequest)return;
   if(date!==entry.date||amount!==entry.amount){matchesStatus='Date or amount changed. Search again.';return}
   matches=items.map((item:any)=>({value:item.id,label:[item.day,item.note||label(item.kind),item.accounts].join(' · ')}));
   matchesStatus=items.length?'':'No matching cash transactions';
  }catch(e){if(request===matchesRequest)matchesStatus=(e as Error).message}
 }
 async function moveToPage(){
  dialog.close();
  unlockScroll?.();unlockScroll=null;
  placement='page';
  await renderTick();document.querySelector<HTMLElement>('.editor-workspace h2')?.focus();
 }
 function drillCategory(category:string){
  const [y,m]=month.split('-').map(Number);
  appliedFilters={search:'',from:month+'-01',to:new Date(Date.UTC(y,m,0)).toISOString().slice(0,10),account:'',category,plan:''};
  go('Transactions');
 }
 function chooseTheme(value:ThemeName){theme=value;selectTheme(value);}

 async function open(mode:string,item?:any){
  if(placement)await closeEditor();
  focusReturn=document.activeElement as HTMLElement;
  form=mode;editing=item;formError='';matches=[];matchesStatus='';writeOffConfirmed=false;
  draftKey=[mode,page,item?.id??'',item?.action??''].join(':');
  const bank=state.accounts.find((a:any)=>a.name==='BCA Bank')?.id??state.accounts.find((a:any)=>a.kind==='bank')?.id??'';
  entry=mode==='Transaction'?(item?{...item.details,ref:crypto.randomUUID(),target:item.id,revision:item.revision}:{kind:'expense',date:state.today,from:bank,to:bank,amount:'',note:'',category:'',plan:'',scope:'Monthly',ref:crypto.randomUUID()})
   :mode==='Receivable'?{action:item?.action??'lend',claim:item?.id,ref:crypto.randomUUID(),
    date:state.today,due:item?.due_day??'',person:item?.name??'',amount:'',recoverable:'',account:bank,category:'',plan:'',
    note:'',forecast:false}
   :mode==='Collection schedule'?{id:item.id,due:item.due_day??'',forecast:item.forecast}
   :mode==='Budget version'?{category:'',effective:month+'-01',amount:'',mode:'daily'}
   :mode==='Plan'?{id:item?.id,name:item?.name??'',kind:item?.kind??(page==='Events'?'event':'annual'),starts:item?.start_day??state.today,ends:item?.end_day??state.today,budget:item?.budget??'',pause_daily:item?.pause_daily??false,icon_key:item?.icon_key??null}
   :mode==='Account'?{id:item?.id,name:item?.name??'',kind:item?.kind??(page==='Wealth'?'investment':'bank'),credit_limit:item?.credit_limit??'',statement_day:item?.statement_day??'',due_day:item?.due_day??'',archived:item?.archived??false,icon_key:item?.icon_key??null,broker_for:item?.broker_for??''}
   :mode==='Market valuation'?{account:item?.account??investmentAccounts[0]?.id??'',date:item?.day??state.today,value:item?.value??'',units:item?.units??'',verified:item?.verified??false}
   :mode==='Opening balance'?{account:bank,date:state.today,amount:''}
   :mode==='Balance snapshot'?{account:bank,date:state.today,amount:'',verified:false}
   :mode==='Savings Circle slot'?{id:item?.id,account:item?.account??savingsAccounts[0]?.id??'',name:item?.name??'',payout_due:item?.payout_day??'',payout_right:item?.payout_right??'',opening_paid:item?.opening_paid??'0',opening_received:item?.opening_received??'0'}
   :mode==='Year schedule'?{year:item?.year??Number(state.today.slice(0,4)),salary:item?.salary??'',payday:item?.payday??25,
    salary_category:item?.salary_category??'',arisan_amount:item?.arisan_amount??'',arisan_interval:item?.arisan_interval??'',
    arisan_first_month:item?.arisan_first_month??'',arisan_last_month:item?.arisan_last_month??'',arisan_day:item?.arisan_day??'',
    investment_monthly:item?.investment_monthly??''}
   :mode==='Annual cap'?{year:item?.year??Number(state.today.slice(0,4)),category:item?.category??'',amount:item?.amount??'',date:item?.date??''}
   :mode==='Category'?{id:item?.id,name:item?.name??'',parent:item?.parent??'',archived:item?.archived??false,effective:state.today,icon_key:item?.icon_key??null}
   :mode==='Setting version'?{name:item?.name??'Warning Threshold',effective:state.today,value:String(item?.value??'')}
   :{id:item?.id,date:item?.day??state.today,title:item?.title??'',amount:item?.amount??'',optional:item?.optional??false,settled_by:item?.settled_by??'',arisan_slot:item?.arisan_slot??'',reserve_key:item?.reserve_key??'',reserve_plan:item?.reserve_plan??''};
  if(mode==='Transaction')entry.scope??='Monthly';
  initialEntry=JSON.stringify(entry);
  if(drafts.has(draftKey))entry={...drafts.get(draftKey)};
  placement=['Budget version','Collection schedule','Annual cap','Setting version'].includes(mode)?'inline':
   ['Year schedule','Plan'].includes(mode)||mode==='Receivable'&&entry.action==='split'||mode==='Transaction'&&both.includes(entry.kind)?'page':'drawer';
  await renderTick();
  if(placement==='drawer'){lockPage();dialog.showModal();dialog.scrollTop=0;dialog.querySelector('h2')?.focus({preventScroll:true})}
  else document.querySelector<HTMLElement>('.editor-workspace h2')?.focus();

 }
 async function save(e:SubmitEvent){
  e.preventDefault();
  if(maskedAccountEdit)return;
  saving=true;formError='';
  const routes:Record<string,string>={Transaction:'transactions',Receivable:'receivables','Collection schedule':'receivables/schedule','Budget version':'budgets',Plan:'plans',Category:'categories','Setting version':'settings','Year schedule':'year-schedules','Annual cap':'annual-caps','Savings Circle slot':'arisan-slots',Account:'accounts','Opening balance':'openings','Market valuation':'valuations','Balance snapshot':'snapshots','Forecast item':'forecast'};
  try{
   const payload={...entry};
   if(['Transaction','Receivable','Opening balance','Market valuation','Balance snapshot','Forecast item'].includes(form)&&!payload.date)throw Error('Choose a date');
   if(['Budget version','Category','Setting version'].includes(form)&&!payload.effective)throw Error('Choose an effective date');
   if(form==='Plan'&&(!payload.starts||!payload.ends))throw Error('Choose start and end dates');

   if(form==='Transaction'){
    if(!out.includes(payload.kind)) delete payload.from;
    if(out.includes(payload.kind)&&!both.includes(payload.kind))delete payload.to;
    if(!spend.includes(payload.kind)&&!['income','dividend','interest'].includes(payload.kind)){delete payload.category;}
    if(!spend.includes(payload.kind)){delete payload.plan;delete payload.scope;delete payload.budget_category;}
    else if(payload.scope==='Annual'){
     const category=state.categories.find((c:any)=>c.id===payload.category);
     payload.budget_category=category?.parent??category?.id;
    }else if(!payload.plan){delete payload.budget_category;}
   }
   if(form==='Budget version'&&!payload.category)throw Error('Choose a category');
   if(form==='Transaction'&&spend.includes(payload.kind)&&!payload.category)throw Error('Choose a category');
   if(form==='Receivable'&&payload.action==='write_off'&&!writeOffConfirmed)throw Error('Confirm the write-off');
   await api(routes[form],payload);
   await closeEditor(true);notify(form==='Transaction'?'Transaction saved':'Changes saved');await load();
   }catch(e){
   const message=(e as Error).message;
   formError=form==='Category'&&message.includes('category_versions_pkey')
    ?'Versi kategori sudah ada pada tanggal ini. Perubahan belum disimpan. Periksa tanggal efektif atau batalkan.'
    :message;
  }finally{saving=false}
 }
 let writeOffConfirmed=false;
 onMount(()=>{
  page=routeFromUrl();load();
  const back=()=>{
   if(moreSheet?.open){closeMore(false);return}
   if(history.state?.moneybookMore){history.replaceState(null,'',location.href)}
   const next=routeFromUrl();if(next!==page)go(next,false,true);
  };
  addEventListener('popstate',back);
  return ()=>{removeEventListener('popstate',back);unlockScroll?.();clearTimeout(toastTimer)};
 });
</script>

<svelte:head><title>Moneybook · Personal finance</title><meta name="viewport" content="width=device-width, initial-scale=1"></svelte:head>
<div class={['shell',{'rail-compact':rail}]}>
 <aside class="workspace-sidebar" id="workspace-sidebar">
  <div class="brand"><PocketMark size={35}/><div>Moneybook<small>PERSONAL WORKSPACE</small></div></div>
  <nav aria-label="Workspace">{#each workspaceGroups as group}<div class="nav-group"><p>{group.label}</p>
   {#each group.items as item}<button class={["nav",{chosen:page===item}]} aria-label={item} title={item} aria-current={page===item?'page':undefined} onclick={()=>go(item)}><Icon name={navIcons[item]} size={22}/><span class="nav-label">{item}</span></button>{/each}
  </div>{/each}</nav>
 </aside>
 <main>
  <header class="workspace-header">
   <button type="button" class="quiet sidebar-toggle" aria-controls="workspace-sidebar" aria-expanded={!rail} aria-label={rail?'Expand sidebar':'Collapse sidebar'} onclick={toggleRail}><Icon name="sidebar" size={17}/></button>
   <div class="desktop-crumb"><span>Personal finance</span> / <strong>{page}</strong></div>
   <div class="mobile-nav">
    <PocketMark size={28}/><span class="mobile-brand">Moneybook</span>
    <button class="mobile-settings" aria-label={page==='Settings'?'Open guide':'Open settings'} onclick={()=>go(page==='Settings'?'Guide':'Settings')}><Icon name={page==='Settings'?'guide':'settings'} size={22}/></button>
   </div>
   {#if state&&!snapshotReadOnly}<button class="primary add-entry" onclick={()=>open('Transaction')}><Icon name="add" size={16}/> <span>Quick entry</span></button>{/if}
  </header>
  {#key page}
  <div data-page={page} class={["content","route-content",{'journal-page':page==='Transactions','dashboard-page':page==='Dashboard','overview-page':page==='Overview'}]}>
   {#if error}<NataState kind="error" title={state?'Refresh failed':'Unable to load Moneybook'} message={error} label={state?'Retry report':'Retry'} action={()=>load()}/>{/if}
   {#if state}
   {#if snapshotDates.length}
    <div class="snapshot-bar">
     <label>As of
      <select aria-label="As of" value={state.today} onchange={e=>switchCutoff(e.currentTarget.value)}>
       {#each snapshotDates as day}<option value={day}>{dateText(day)}</option>{/each}
      </select>
     </label>
    </div>
   {/if}
   <div class="title-row report-title"><div class={amountScope?'amount-title':undefined}>
    <h1>{page}</h1>
    {#if amountScope}<AmountVisibility hidden={hiddenAmounts[amountScope]} toggle={()=>toggleAmounts(amountScope!)}/>{/if}
   </div>
    {#if ['Overview','Dashboard','Monthly Budget'].includes(page)}
     <div class="period-control period-nav" role="group" aria-label="Reporting period"><button type="button" class="period-step" aria-label="Previous month" onclick={()=>shiftMonth(-1)}><Icon name="previous" size={16}/></button>
      <PeriodPicker mode="month" label="Period" today={state.today} bind:value={month} onchange={()=>{selectedBar='';load()}}/>
      <button type="button" class="period-step" disabled={state.snapshot&&month>=state.today.slice(0,7)} aria-label="Next month" onclick={()=>shiftMonth(1)}><Icon name="next" size={16}/></button></div>
    {/if}
   </div>
   {#if placement==='page'}
    <section class="panel editor-workspace full-editor" aria-label={form}>{@render editor()}</section>
   {:else if reportPages.includes(page)&&state.selected!==month}
    {#if !error}{@render reportLoading('Loading selected period…')}{/if}
   {:else if page==='Overview'}
    {@const report=state.wealth}
    {@const funds=report.protectedFunds}
    {@const liquidity=report.cash}
    {@const worth=report.netWorth}
    <div class="home-layout"><div class="overview-top">
    <section class="overview-pace pocket-hero">
     <div class="pocket-hero-copy"><h2>Spendable Cash</h2>
      <div class="safe">{homeMoney(liquidity.spendable)}</div>
      <p class="sub">{liquidity.provisional?'Provisional · ':''}{liquidity.horizon?'Through '+dateText(liquidity.horizon):'Set a cash horizon'}</p>
     </div>
     <div class="hero-nata"><PocketArt pose={!state.accounts.length?'empty':Number(liquidity.shortfall)>0?'worry':'ledger'} eager/></div>
    </section>
    <section class="overview-balance cash-summary">
     <div class="balance-heading"><span>As of {dateText(state.today)}</span><button class="link" onclick={()=>go('Accounts')}>Accounts →</button></div>
     <button class="cash-line" onclick={()=>go('Savings Goals')}><span>Protected Funds{funds.provisional?' · Partial':''}</span><b>{funds.currentValue==null?'Unknown':homeMoney(funds.currentValue)}</b></button>
     <button class="cash-line" onclick={()=>go('Wealth')}><span>Conservative Net Worth{worth.provisional?' · Partial':''}</span><b>{homeMoney(worth.conservative)}</b></button>
     <div class="cash-line"><span>Safe to Spend{liquidity.provisional?' · Provisional':''}</span><b>{liquidity.safeToSpend==null?'Unknown':homeMoney(liquidity.safeToSpend)}</b></div>
     {#if Number(liquidity.shortfall)>0}<p class="valuation-warning">Cash shortfall · {homeMoney(liquidity.shortfall)}</p>{/if}
     {#if +worth.atRisk>0}<div class="cash-line risk"><span>Claims at risk</span><b>{homeMoney(worth.atRisk)}</b></div>{/if}
     <button class="link reveal" aria-expanded={breakdown} aria-controls="cash-breakdown" onclick={()=>breakdown=!breakdown}>{breakdown?'Hide':'View'} breakdown</button>
     <div id="cash-breakdown" class="fold" inert={!breakdown} aria-hidden={!breakdown}><div>
      <form class="horizon" onsubmit={e=>{e.preventDefault();updateHorizon()}}>
       <label>Reserve through<input type="date" min={state.today} bind:value={horizon}/></label>
       <label>Budget<select bind:value={selectedBudget}><option value="">All discretionary</option>{#each state.budgets.filter(b=>b.mode!=='fixed') as b}<option value={b.category}>{b.name}</option>{/each}</select></label>
       <button class="primary">Apply</button><button type="button" class="link" onclick={()=>{horizon='';selectedBudget='';updateHorizon()}}>Next salary</button>
      </form>
      {#if horizonError}<NataState kind="error" message={horizonError} label="Retry calculation" action={updateHorizon}/>{/if}
      {#if !liquidity.horizon}<p class="sub">Pilih tanggal atau atur jadwal gaji untuk menghitung cadangan tagihan.</p>{/if}
      {#each [['Liquid cash',liquidity.liquid],['Earmarked cash',liquidity.earmarkedLiquid],['Required reserve',liquidity.requiredReserve],['Card debt',exact(-debt)],['Net cash',exact(cash+debt)],['Nominal net worth',worth.nominal]] as [label,value]}
       <div class="cash-line"><span>{label}</span><b>{homeMoney(value)}</b></div>
      {/each}
      {#each liquidity.obligations as bill}<p class="sub">{bill.day} · {bill.title} · {homeMoney(bill.amount)}{bill.estimated?' · Estimated':''}</p>{/each}
      <button class="link" onclick={()=>go('Savings Circle')}>Review claims →</button>
     </div></div>
    </section>
    <section class="panel pinned-budget home-priorities" aria-label="Pinned budgets">
     <div class="panel-head"><h2>Pinned budgets</h2><button class="link" onclick={()=>go('Monthly Budget')}>Monthly budget <Icon name="next" size={16}/></button></div>
     {#each pinned as item}{@render budgetRow(item,true,hiddenAmounts.Overview)}
     {:else}<p class="sub">Belum ada anggaran Coffee atau Meals.</p>{/each}
    </section>
    </div>
    <div class="home-highlights">
    {#if urgent[0]}
     <button class="home-alert" onclick={()=>drillCategory(urgent[0].category)}><PocketArt pose="worry"/><span><strong>{urgent[0].name} · {budgetStatus(urgent[0],state)}</strong><small>Review budget</small></span><Icon name="next" size={18}/></button>
    {:else if nextBills[0]}
     <button class="home-alert next-charge" onclick={()=>go('Forecast')}><PocketArt pose="calendar"/><span><strong>{nextBills[0].title}</strong><small>Due {dateText(nextBills[0].day)}</small></span><strong>{homeMoney(exact(-amount(nextBills[0].amount)))}</strong></button>
    {/if}
    </div>
    <section class="panel clean-recent"><div class="panel-head"><h2>Recent activity</h2><button class="link" onclick={showAllActivity}>View all <Icon name="next" size={16}/></button></div>{@render activity(tx.slice(0,5),hiddenAmounts.Overview)}</section>
    <div class="home-followup">
    {#if dueReceivables>0n}<button class="receivable-link" onclick={()=>go('Receivables')}><Icon name="receivables"/><span>Receivables <small>Uang yang belum diterima</small></span><strong>{homeMoney(exact(dueReceivables))}</strong><span>View</span></button>{/if}
    {#if cash+debt<0n}<p class="notice" role="status">Kas tidak cukup untuk melunasi utang kartu saat ini.</p>
    {:else if cashFloor>0&&Number(exact(cash+debt))<cashFloor}<p class="notice" role="status">Kas setelah utang kartu berada di bawah batas {hiddenAmounts.Overview?amountMask:whole(cashFloor)}.</p>{/if}
    {#if nextBills.length>(urgent.length?0:1)}
     <section class="panel next-bills"><div class="panel-head"><h2>Upcoming charges</h2><button class="link" onclick={()=>go('Forecast')}>Forecast →</button></div>
      {#each nextBills.slice(urgent.length?0:1) as item}<div class="bill-row"><b>{item.title}</b><span>{dateText(item.day)}</span><strong>{homeMoney(exact(-amount(item.amount)))}</strong></div>{/each}
     </section>
    {/if}
    {#if state.budgets.some((b:any)=>!pinned.includes(b))}
     <section class="panel inset"><div class="panel-head"><h2>Other budgets</h2><button class="link" onclick={()=>go('Monthly Budget')}>View budget <Icon name="next" size={16}/></button></div>
      {#each state.budgets.filter((b:any)=>!pinned.includes(b)) as b}{@render budgetRow(b,false,hiddenAmounts.Overview)}{/each}
     </section>
    {/if}
    </div></div>
   {:else if page==='Dashboard'}
    <section class="dashboard-position" aria-label="Current financial position">
     <div><span>Conservative net worth{state.wealth.netWorth.provisional?" · Partial":""}</span><strong>{money(exact(net))}</strong><small>As of {dateText(state.today)}</small></div>
     <div><span>Current cash</span><strong>{money(exact(cash))}</strong><small>Bank, wallets and cash</small></div>
     <div><span>Card debt</span><strong>{money(exact(-debt))}</strong><small>Outstanding balance</small></div>
     <div><span>Net cash</span><strong>{money(exact(cash+debt))}</strong><small>Cash less card debt</small></div>
    </section>
    <Bridge {api} {money} {month} today={state.today}/>
    <div class="analysis-grid">
     <section class="panel cashflow">
      <div class="chart-heading"><div><h2>Income & spending</h2><p class="sub">Cash flow · {monthLabel(flowMonth,true)}</p></div>
       <div class="chart-periods" role="group" aria-label="Cash flow history">{#each [3,6,12] as range}<button type="button" aria-pressed={historyRange===range} onclick={()=>setHistoryRange(range)}>{range}M</button>{/each}</div></div>
      <div class="flow-metrics" aria-live="polite" aria-label={'Cash flow for '+monthLabel(flowMonth,true)}>
       <div><span><i></i>Income</span><strong>{!flow||flow.empty?'—':money(flow.earnings)}</strong></div>
       <div><span><i></i>Spending</span><strong>{!flow||flow.empty?'—':money(flow.spending)}</strong></div>
       <div><span>Net flow</span><strong>{!flow||flow.empty?'—':money(exact(amount(flow.earnings)-amount(flow.spending)))}</strong></div>
       <div><span>Savings rate</span><strong>{monthSavings}</strong></div>
      </div>
      {#if series.some(p=>!p.empty)}
       <div class="monthly-chart chart-bleed">
         <div class="bar-grid" role="group" aria-label="Monthly totals" onpointermove={scrubBars} style:grid-template-columns={'repeat('+series.length+',minmax(0,1fr))'}>{#each series as point, index}
          <button data-chart-month={point.month} class={['bar-cluster',{'active-bar':selectedPoint?.month===point.month}]}
           aria-label={monthLabel(point.month,true)+(point.empty?', no activity':', income '+whole(point.earnings)+', spending '+whole(point.spending))}
           onclick={()=>selectedBar=point.month} onfocus={()=>selectedBar=point.month} onpointerenter={()=>selectedBar=point.month}>
           <span class="bar-pair"><i style:height={pct(point.earnings,tick*4)+'%'}></i><i style:height={pct(point.spending,tick*4)+'%'}></i></span>
           <small class={index%2===0?'alternate':''}>{monthLabel(point.month)}</small>
          </button>
         {/each}</div>
       </div>
       <div class="chart-foot"><small>{state.tracking?'Tracking since '+state.tracking:'Date based on ledger activity'}</small>
        {#if selectedPoint&&!selectedPoint.empty}<button class="link" onclick={()=>filterMonth(selectedPoint.month)}>View {monthLabel(selectedPoint.month)} transactions →</button>{/if}
       </div>
      {:else}<NataState kind="empty" title="No monthly history" message="Grafik muncul saat ada pemasukan atau pengeluaran di periode ini." label="View activity" action={showAllActivity}/>{/if}
     </section>
     <section class="panel position-statement">
      <h2>Asset allocation</h2><p class="sub">Current position · {dateText(state.today)}</p>
      <dl class="positions">
       <div><dt><i></i>Cash</dt><dd>{whole(exact(cash))}</dd></div><div><dt><i></i>Investments</dt><dd>{state.wealth.portfolio.currentValue==null?'Unknown':whole(exact(portfolio))}</dd></div>
       <div><dt><i></i>Savings Circle</dt><dd>{whole(exact(otherAssets))}</dd></div>
       {#if dueReceivables>0n}<div><dt><i class="receivables-dot"></i>Receivables</dt><dd>{whole(exact(dueReceivables))}</dd></div>{/if}
       <div><dt>Card liabilities</dt><dd>{whole(exact(-debt))}</dd></div>

      </dl>
      {#if [cash,portfolio,otherAssets,dueReceivables].some(v=>v>0n)}
      <div class="asset-stripe" aria-label="Asset allocation">
       {#each [cash,portfolio,otherAssets,dueReceivables] as v,i}<i class={'asset-'+i} style:flex-grow={Math.max(0,Number(v))}></i>{/each}
      </div>
      {/if}
      <small class="assets-caption">Positive assets only{state.wealth.portfolio.unvalued?' · '+state.wealth.portfolio.unvalued+' unvalued':''}{staleValuations?' · '+staleValuations+' valuations to review':''}</small>
     </section>
    </div>
    <div class="analysis-grid detail-grid">
     <section class="panel pace-panel">
      {#if paceChart&&(dailyBudget>0n||paceChart.points.some(p=>p.change!==0n))}
       {#key month}<SpendingPace {...paceChart} {month} budget={dailyBudget} format={formatPace} scale={SCALE}/>{/key}
      {:else}
       <div class="chart-heading"><h2>Spending pace</h2><button class="link" onclick={()=>go('Monthly Budget')}>Budget →</button></div>
       <p class="panel-empty">{month>state.today.slice(0,7)?'Periode ini belum dimulai.':'Belum ada anggaran harian atau riwayat belanja untuk periode ini.'}</p>
      {/if}
     </section>
     <section class="panel category-panel">
      <div class="chart-heading"><h2>Budget overview</h2><button class="link" onclick={()=>go('Monthly Budget')}>Monthly budget →</button></div>
      {#if pinned.length}{#each pinned as item}{@render budgetRow(item,true)}{/each}{/if}
      <h3 class="spend-breakdown-title">Spending breakdown</h3>
      <dl class="comparison-list">
       <div><dt>vs. previous month</dt><dd>{compare(state.summary.spending,state.summary.prior,state.summary.prior_count)}</dd></div>
       <div><dt>vs. same month last year</dt><dd>{compare(state.summary.spending,state.summary.prior_year,state.summary.prior_year_count)}</dd></div>
      </dl>
      <p class="sub">{state.summary.elapsed??0} hari pertama di tiap periode.</p>
      {#each (state.categoryShare??[]).slice(0,8) as slice}
       <div class="breakdown-row"><span class="identity-label"><Icon name={categoryGlyph(slice.category,state)} size={18}/>{slice.name}</span><div><progress max="100" value={pct(slice.spent,state.summary.spending)} aria-label={slice.name}></progress></div>
        <strong>{whole(slice.spent)}</strong><small>{Math.round(pct(slice.spent,state.summary.spending))}%</small></div>
      {:else}<p class="panel-empty">Belum ada pengeluaran pada periode ini.</p>{/each}
     </section>
    </div>
    <section class="panel forecast-panel inset">
     <div class="chart-heading"><div><div class="section-kicker">Through December {forecastHorizon}</div><h2>Cash outlook</h2></div><button class="link" onclick={()=>go('Forecast')}>Open forecast →</button></div>
     {#if dashForecast}
      <div class="pace-summary"><div><span>Lowest baseline · {dashForecast.base.lowDay}</span><strong>{whole(exact(dashForecast.base.low))}</strong></div>
       <div><span>Year end with optional items</span><strong>{whole(exact(dashForecast.plus.running))}</strong></div></div>
      <LineChart title="Projected daily cash balances compared with the current balance" lines={dashForecast.lines} pointLabel={(x)=>forecastDate(x,state.today)} start={0} end={dashForecast.max} labels={dashForecast.labels} />
      <div class="line-legend"><span><i></i>Baseline</span><span><i class="dashed"></i>With optional items</span></div>
     {:else if state.snapshot}<p class="panel-empty">Pilih tanggal lebih awal untuk melihat proyeksi.</p>
     {:else}<p class="panel-empty">Tambahkan tagihan atau pemasukan terjadwal untuk mulai membuat proyeksi.</p>{/if}
    </section>
    <section class="panel recent-report"><div class="panel-head"><div><div class="section-kicker">Ledger activity</div><h2>Recent transactions</h2></div><button class="link" onclick={showAllActivity}>All activity →</button></div>{@render activity(tx.slice(0,4))}</section>
   {:else if page==='Split receipt'}
    {#if receiptDraft}<ReceiptSplit bind:draft={receiptDraft} accounts={optionsFor(state.accounts.filter((a:any)=>!a.archived&&['bank','cash','wallet','credit'].includes(a.kind)))} categories={categoriesFor(state)} plans={optionsFor(state.plans)} today={state.today} {money} onSaved={receiptSaved} onReturn={()=>go('Receivables')}/>{:else}<p role="status">Preparing receipt editor…</p>{/if}
   {:else if page==='Receivables'}
    <div class="receivables-layout"><section class="pocket-hero receivables-hero">
     <div class="pocket-hero-copy"><h2>Outstanding</h2><div class="safe" aria-live="polite">{receiptPending?(error?'Unavailable':'Updating…'):money(exact(dueReceivables))}</div>
      <p class="sub">Kas bertambah saat dibayar.</p></div>
     <div class="hero-nata"><PocketArt pose={receiptPending||dueReceivables>0n?'split':state.receivables?.some((claim:any)=>claim.status==='Settled'&&Number(claim.collected)>0&&Number(claim.written_off)===0)?'celebrate':'empty'}/></div>
     <div class="hero-footer receivable-actions">
      <button class="primary" onclick={()=>go('Split receipt')}><Icon name="receipt" size={20}/> Split receipt</button>
      <button class="quiet" onclick={()=>open('Receivable',{action:'lend'})}>Record loan</button>
      <button class="quiet" onclick={()=>open('Receivable',{action:'split'})}>Split expense</button>
      <button class="quiet" onclick={()=>open('Receivable',{action:'opening'})}>Opening receivable</button>
     </div>
    </section>
    <div class="claims-column">
    {#if receiptError}<NataState kind="error" message={receiptError} label="Retry receipts" action={loadReceipts}/>{/if}
    {#if receipts.length}
     <section class="panel inset receipt-list"><h2>By receipt</h2>
      {#each receipts as bill}
       <details><summary><span class="identity-icon"><Icon name="receipt" size={22}/></span><span><strong>{bill.payload.merchant}</strong><small>{bill.payload.date} · Personal expense {money(bill.payload.own)}</small></span><strong>{money(bill.payload.total)}</strong></summary>
        <dl>{#each bill.claims as claim}
         <div><dt>{claim.name} <span class="status-chip neutral">{claim.status}</span></dt><dd>{money(claim.outstanding)} remaining</dd></div>
        {/each}</dl>
        {#if bill.claims.every((claim:any)=>amount(claim.collected)===0n&&amount(claim.written_off)===0n)}<button class="quiet" onclick={()=>editReceipt(bill)}>Correct receipt</button>{/if}
       </details>
      {/each}
     </section>
    {/if}
    {#if !receiptPending}
    <section class="panel inset receivables-list">
     <div class="panel-head"><h2>By person</h2><span class="sub">{receivableGroups.length} {receivableGroups.length===1?'person':'people'}</span></div>
     {#each receivableGroups as claims}
      <div class="person-claims">
      {#if claims.length>1}<h3>{claims[0].name} <small>{claims.length} receivables</small></h3>{/if}
      {#each claims as item}
      <details class="claim">
       <summary><span class="person-avatar" aria-hidden="true">{item.name.slice(0,1).toUpperCase()}</span><span class="person-name"><strong>{item.name}</strong><small>{item.memo||'Receivable'}{item.due_day?' · Due '+dateText(item.due_day):''}</small></span>
        <span class={['status-chip',item.status==='Overdue'?'warning':item.status==='Settled'?'success':'neutral']}>{item.status}</span>
        <strong class="claim-amount">{money(item.outstanding)}</strong><Icon name="chevron" size={17}/></summary>
       <dl class="claim-data"><div><dt>Opened</dt><dd>{item.opened_day}</dd></div><div><dt>Original</dt><dd>{money(item.original)}</dd></div>
        <div><dt>Collected</dt><dd>{money(item.collected)}</dd></div><div><dt>Written off</dt><dd>{money(item.written_off)}</dd></div></dl>
       {#if Number(item.outstanding)>0}<div class="claim-actions">
        <button class="primary" onclick={()=>open('Receivable',{...item,action:'collect'})}>Collect payment</button>
        <button class="quiet" onclick={()=>open('Collection schedule',item)}>Edit due date</button>
        <button class="quiet danger-action" onclick={()=>open('Receivable',{...item,action:'write_off'})}>Write off</button>
       </div>{/if}
       {#if placement==='inline'&&form==='Collection schedule'&&editing?.id===item.id}{@render inlineEditor()}{/if}
      </details>
     {/each}</div>
     {:else}<p class="panel-empty">Belum ada piutang. Catat pinjaman atau bagian belanja yang akan diganti.</p>{/each}
    </section>{/if}</div></div>
   {:else if page==='Transactions'}
    <div class="activity-layout">
    <section class="ledger-feed" tabindex="-1" aria-label="Transaction history">
     <ActivityFilters bind:this={filters} resultLabel={activityError||activityLoading?'':(offset||more?(offset+1)+'–'+(offset+tx.length)+' shown':tx.length+' '+(tx.length===1?'entry':'entries'))} applied={appliedFilters} today={state.today} accounts={accountsFor(state)} categories={categoriesFor(state)} plans={optionsFor(state.plans)} apply={filterActivity}/>
     {#if activityLoading&&!tx.length}<NataState kind="loading" title="Loading transactions…"/>
     {:else if activityError}<NataState kind="error" message={activityError} label="Retry transactions" action={()=>list(true)}/>
     {:else}
      <div class="ledger-rows">
       {#each groupDays(tx) as [day,entries] (day)}
        <div class="ledger-group">
         <h2 class="ledger-day"><time datetime={day}>{activityDay.format(new Date(day+'T00:00Z'))}</time></h2>
         {#each entries as t (t.id)}
          {@const row=journalRow(t,state)}
          {@const selected=selectedTransactionId===String(t.id)}
          <button class="ledger-row" aria-expanded={selected} aria-labelledby={'row-'+t.id} aria-describedby={'meta-'+t.id+' amount-'+t.id} onclick={()=>toggleTransaction(String(t.id))}>
           {@render ledgerLine(t,row)}
          </button>
          {#if selected}{@render transactionDetail('inline-detail')}{/if}
         {/each}
        </div>
       {:else}
        {#if Object.values(appliedFilters).some(Boolean)}
         <NataState kind="filtered" title="No transactions found" message="Coba kata kunci atau periode lain." label="Reset filters" action={()=>filters.reset()}/>
        {:else}
         <NataState kind="empty" title="No transactions yet" message="Mulai dari rekening, lalu catat transaksi pertamamu." label={state.accounts.length?'Add transaction':'Set up account'} action={()=>state.accounts.length?open('Transaction'):go('Accounts')}/>
        {/if}
       {/each}
      </div>
     {/if}
     {#if !activityLoading&&!activityError&&(offset||more)}
      <div class="page-controls"><button class="quiet" disabled={!offset} onclick={()=>activityPage(-50)}>Previous</button><button class="quiet" disabled={!more} onclick={()=>activityPage(50)}>Next</button></div>
     {/if}
    </section>
    {#if selectedTransaction}{@render transactionDetail('desktop-detail')}{/if}
    </div>
   {:else if page==='Accounts'}
    <div class="account-layout">
     <section class="panel account-list">
      <div class="panel-head"><h2>Ledger balances</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Account')}><Icon name="add" size={18}/>Add account</button>{/if}</div>
      {#each groups as group}
       {@const members=state.accounts.filter((a:any)=>group.types.includes(a.kind))}
       {#if members.length}
        <h3 class="row-group">{group.title}</h3>
        {#each members as a (a.id)}
         <div class="activity account-row">
          <button class="account-main" onclick={()=>accountDetail(a.id)} aria-haspopup="dialog" title="Account details">
           <span class="identity-icon"><Icon name={accountIcon(a)} size={22}/></span>
           <span class="account-name"><strong>{a.name}</strong><small>{a.kind==='arisan'?'Savings Circle':a.kind==='investment'?'Cost basis':a.kind==='credit'?'Outstanding':label(a.kind)}{a.archived?' · Archived':''}</small>
            {#if checkable(a)}
             {#await latestCheck(a.id,state) then o}
              {#if o}<small class={{risk:o.status!=="reconciled"}}>{o.status==='reconciled'?'Matched':o.status==='review'?'Needs review':label(o.status)} · {o.day}{o.variance==null?' · Unknown':+o.variance?' · '+(o.measure==='units'?o.variance+' units':accountMoney(o.variance)):''}</small>{/if}
             {:catch}<small class="risk">Check unavailable</small>{/await}
            {/if}
           </span>
           <b>{accountMoney(a.kind==='credit'?exact(-amount(a.balance)):a.balance)}</b>
          </button>
          {@render editAction('Account',a)}
          {#if a.credit_limit||a.due_day}<small class="card-info">{a.credit_limit?'Available '+accountMoney(exact(amount(a.credit_limit)+amount(a.balance))):''}{a.due_day?' · Due day '+a.due_day:''}</small>{/if}
         </div>
        {/each}
       {/if}
      {/each}
      {#if !state.accounts.some((a:any)=>a.kind!=='receivable')}<NataState kind="empty" title="No accounts yet" message="Gunakan Add account untuk mencatat rekening pertama. Setelah itu, isi saldo awal."/>{/if}
     </section>
     <div class="account-aside">
      <section class="balance-strip">
       <span>Cash after card debt</span><strong>{accountMoney(exact(cash+debt))}</strong><small>As of {dateText(state.today)}</small>
       <dl><div><dt>Current cash</dt><dd>{accountMoney(exact(cash))}</dd></div><div><dt>Card debt</dt><dd>{accountMoney(exact(-debt))}</dd></div></dl>
      </section>
      {#if state.cardStatements?.length}
       <section class="panel statements"><h2>Credit card statements</h2>
        {#each state.cardStatements as card}
         <h3>{state.accounts.find((a:any)=>a.id===card.account)?.name}</h3><p class="sub">{card.verified?'Verified':'Provisional'} · {dateText(card.as_of)}</p>
         <dl class="positions"><div><dt>Due {dateText(card.statement_due)}</dt><dd>{accountMoney(card.statement_left)}</dd></div>
         <div><dt>Unbilled</dt><dd>{accountMoney(card.unbilled)}</dd></div></dl><p class="sub">Estimated due {dateText(card.unbilled_due)}</p>
        {/each}
       </section>
      {/if}
      <section class="panel reconciliation"><h2>Balance history</h2>
       <p class="sub">Buka rekening untuk membandingkan saldo buku dengan mutasi.</p>
       <div class="button-line">{#if !state.snapshot}<button class="quiet" onclick={()=>open('Opening balance')}>Opening balance</button>{/if}{#if !state.snapshot}<button class="primary" onclick={()=>open('Balance snapshot')}>Add snapshot</button>{/if}</div>
      </section>
     </div>
    </div>
   {:else if ['Wealth','Savings Goals','Savings Circle'].includes(page)}
    <Wealth {state} {page} {open} {go} {api} {load} money={page==='Wealth'?wealthMoney:money} amountsHidden={page==='Wealth'&&hiddenAmounts.Wealth} showAmounts={()=>toggleAmounts('Wealth')} {notify}/>
   {:else if page==='Monthly Budget'}
    <div class="budget-layout">
     <section class="panel routine-categories">
      <div class="panel-head"><h2>Routine spending</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Budget version')}>New budget version</button>{/if}</div>
      {#if placement==='inline'&&form==='Budget version'}{@render inlineEditor()}{/if}
      {#if urgent[0]}<NataState kind="alert" title={urgent[0].name+' · '+budgetStatus(urgent[0],state)} message="Periksa transaksi yang memakai anggaran ini." label="Review spending" action={()=>drillCategory(urgent[0].category)}/>{/if}
      {#each budgetMethods as method}
       {@const rows=state.budgets.filter((b:any)=>b.mode===method.value)}
       {#if rows.length}<h3 class="row-group">{method.label}</h3>
        {#each rows as b}{@render budgetRow(b,false)}{/each}
       {/if}
      {/each}
      {#each state.budgets.filter((b:any)=>!budgetMethods.some(m=>m.value===b.mode)) as b}{@render budgetRow(b,false)}{/each}
      {#if !state.budgets.length}<NataState kind="schedule" title="No monthly budget" message="Pilih bulan lain atau buat anggaran lewat New budget version."/>{/if}
     </section>
     {#if state.budgets.length}
      <div class="budget-aside">
       <section class="routine-summary balance-strip" aria-label="Monthly budget totals">
        <dl class="remaining"><div><dt><span>{routineRemaining<0n?'Overspent by':'Remaining'}</span> · {monthLabel(month,true)}</dt>
         <dd>{money(exact(routineRemaining<0n?-routineRemaining:routineRemaining))}</dd></div></dl>
        {#if routineTotal>0n}<progress max="100" value={pct(routineSpent,routineTotal)} aria-label="Total routine budget used" aria-valuetext={money(exact(routineSpent))+' spent of '+money(exact(routineTotal))}></progress>{/if}
        <dl><div><dt>Spent</dt><dd>{money(exact(routineSpent))}</dd></div><div><dt>Budget</dt><dd>{money(exact(routineTotal))}</dd></div></dl>
       </section>
       {#if dailyBudget>0n&&paceChart}<section class="panel budget-chart">
        {#key month}<SpendingPace {...paceChart} {month} budget={dailyBudget} format={formatPace} scale={SCALE} compareInitially/>{/key}
       </section>{/if}
      </div>
     {/if}
    </div>
   {:else if page==='Annual Budget'||page==='Events'}
    <div class="planning-layout">
     <section class="panel plans-list">
      <div class="panel-head"><h2>{page==='Events'?'Events & trips':'Spending plans'}</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Plan')}><Icon name="add" size={18}/>Add {page==='Events'?'event':'plan'}</button>{/if}</div>
      {#each plans as p}
       {@const left=amount(p.budget)-amount(p.spent)}
       <article class="plan">
        <div class="activity"><span class="identity-icon"><Icon name={planIcon(p)} size={23}/></span>
         <div class="transname"><b>{p.name}</b><small>{p.source_undated?'Dates pending':dateText(p.start_day)+(p.end_day!==p.start_day?' – '+dateText(p.end_day):'')}</small></div>
         {@render editAction('Plan',p)}
        </div>
        <div class="plan-figures"><span>{money(p.spent)} <small>of {money(p.budget)}</small></span>
         <span class={['status-chip',left<0n?'warning':left===0n&&amount(p.spent)>0n?'success':'neutral']}>{left<0n?'Overspent':amount(p.spent)>0n?(left===0n?'Realized':'Partially realized'):'Planned'}</span>
        </div>
        <progress class={left<0n?'danger':''} max="100" value={pct(p.spent,p.budget)} aria-label={p.name}></progress>
        <div class="plan-foot"><span>{money(exact(left<0n?-left:left))} {left<0n?'over budget':'remaining'}</span>
         <button class="link" onclick={()=>showHistory('plan',p.id)}>Activity <Icon name="next" size={16}/></button></div>
       </article>
      {:else}<NataState kind="schedule" title={page==='Events'?'No events yet':'No annual plans yet'} message="Tambahkan rencana dan hubungkan transaksi terkait."/>{/each}
     </section>
     <div class="planning-side">
      {#if plans.length}
       <section class="plan-summary">
        <div><span>{page==='Events'?'Event budgets':'Plan budgets'} · All years</span>
         <strong>{money(exact(sum(plans,'budget')))}</strong>
         <small>{money(exact(sum(plans,'spent')))} spent</small></div>
        <PocketArt pose="calendar"/>
       </section>
      {/if}
      {#if page==='Annual Budget'}
       <section class="panel caps-list">
        <div class="panel-head"><h2>Annual caps</h2>{#if !state.snapshot}<button class="quiet" onclick={()=>open('Annual cap')}>Add cap</button>{/if}</div>
        {#if placement==='inline'&&form==='Annual cap'&&!editing}{@render inlineEditor()}{/if}
        {#each state.annualCaps??[] as cap}
         <div class="plan"><div class="activity"><div class="transname"><b>{cap.name}</b><small>{cap.year} · Events {money(cap.planned_events)}</small></div>{@render editAction('Annual cap',cap)}</div>
          <div class="plan-figures"><span>{money(cap.spent)} <small>of {money(cap.amount)}</small></span></div>
          <progress max="100" value={pct(cap.spent,cap.amount)} aria-label={cap.name}></progress>
          {#if placement==='inline'&&form==='Annual cap'&&editing?.year===cap.year&&editing?.category===cap.category}{@render inlineEditor()}{/if}</div>
        {:else}<p class="sub">Belum ada batas belanja tahunan per kategori.</p>{/each}
       </section>
      {/if}
     </div>
    </div>
   {:else if page==='Forecast'}
    <div class="forecast-layout">
    <section class="panel forecast-report">
     <div class="panel-head"><h2>Cash projection</h2><PeriodPicker mode="year" label="Through year" today={state.today} minYear={Number(state.today.slice(0,4))} maxYear={Number(state.today.slice(0,4))+1} bind:value={forecastYear}/></div>
     <div class="outlook"><span>{snapshotDates.length&&state.today===forecastYear+'-12-31'?'Recorded close':'Year-end cash'} · {forecastYear}</span><strong>{projected.points.length?money(exact(projected.running)):snapshotDates.length&&state.today===forecastYear+'-12-31'?money(exact(cash)):'—'}</strong>
      <dl><div><dt>Current cash</dt><dd>{money(exact(cash))}</dd><small>{dateText(state.today)}</small></div>
       <div><dt>Lowest cash</dt><dd>{projected.points.length?money(exact(projected.low)):'—'}</dd>{#if projected.points.length}<small>{dateText(projected.lowDay)}</small>{/if}</div></dl>
     </div>
     {#if !snapshotDates.length||state.today!==forecastYear+'-12-31'}
     <label class="check-scenario"><input type="checkbox" bind:checked={extra}>Include optional income or expenses</label>
     {/if}
     <fieldset class="radio-options compact"><legend class="sr-only">View</legend>{#each ['Projection','Obligations'] as view}
      <label><input type="radio" name="forecast-view" bind:group={forecastView} value={view}/><span>{view}</span></label>
     {/each}</fieldset>
     {#if projected.low<0n}<NataState kind="alert" title="Projected shortfall" message={'Saldo proyeksi turun di bawah nol pada '+projected.lowDay+'.'}/>{/if}
     {#if forecastView==='Projection'}
      {#if projected.points.length&&projectionChart}
       {#key forecastYear}
        <LineChart title="Projected balance by day" lines={projectionChart.lines.filter(line=>extra?line.dashed:!line.dashed)} pointLabel={(x)=>forecastDate(x,state.today)} start={0} end={projectionChart.max} labels={projectionChart.labels}/>
       {/key}
       <div class="line-legend"><span><i class={extra?'dashed optional':''}></i>{extra?'With optional items':'Baseline forecast'}</span></div>
       <details class="projection-list"><summary>Projected balances <Icon name="chevron" size={16}/></summary>
        {#each projected.points as point}
         <div class="activity"><div class="transname"><b>{dateText(point.day)}</b><small>Change {money(exact(point.delta))}</small></div><b>{money(exact(point.running))}</b></div>
        {/each}
       </details>
      {:else if state.snapshot}<NataState kind="schedule" title="No remaining projections" message="Pilih tanggal lebih awal untuk membandingkan proyeksi."/>
      {:else}<NataState kind="schedule" title="No upcoming schedules" message="Belum ada jadwal tersisa hingga akhir tahun." label="Add schedule" action={()=>open('Forecast item')}/>{/if}
     {:else}
      {#each (state.generatedForecast??[]).filter((r:any)=>r.day.slice(0,4)<=forecastYear).slice(0,120) as row}
       <div class="activity"><div class="transname"><b>{row.title}</b><small>{row.day} · Planned</small></div><b>{money(row.amount)}</b></div>
      {:else}<p class="sub">Belum ada kewajiban dari rencana yang terhubung.</p>{/each}
     {/if}
    </section>
    <section class="panel forecast-agenda"><div class="panel-head"><h2>Schedules</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Forecast item')}><Icon name="add" size={18}/>Add schedule</button>{/if}</div>
     {#each state.forecast.filter((item:any)=>item.day.slice(0,4)<=forecastYear) as item}<div class="activity"><div class="transname"><b>{item.title}</b><small>{dateText(item.day)} · {item.settlement_valid?'Settled':item.settled_by?'Review match':item.optional?'Optional':'Scheduled'}</small></div><b>{money(item.amount)}</b>{@render editAction('Forecast item',item)}</div>
      {:else}<p class="sub">Belum ada jadwal manual hingga akhir {forecastYear}.</p>{/each}
    </section>
    <Plan {api} {money} {go} refresh={load} report={planReport(api,state)} today={state.today}/>
    </div>
   {:else if page==='Settings'}
    <div class="settings-layout"><section class="panel appearance-panel"><div><h2>Appearance</h2><p class="sub">Tema berlaku untuk perangkat ini.</p></div>
     <fieldset class="radio-options compact"><legend class="sr-only">Colorway</legend>{#each Object.entries(themeNames) as [value,title]}
      <label><input type="radio" name="colorway" checked={theme===value} onchange={()=>chooseTheme(value as ThemeName)}/><span><i style:background={palettes[value as ThemeName].brand}></i>{title}</span></label>
     {/each}</fieldset></section>
    <section class="panel directory"><div class="panel-head"><h2>Category directory</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Category')}>Add category</button>{/if}</div>
     <label class="category-search"><Icon name="search" size={18}/><input type="search" aria-label="Find category" placeholder="Find a category" bind:value={categoryQuery}/></label>
     {#each state.categories.filter((c:any)=>c.name.toLowerCase().includes(categoryQuery.toLowerCase().trim())) as c}<div class="activity"><div class="transname"><b class="identity-label"><span class="identity-icon"><Icon name={categoryGlyph(c.id,state)} size={22}/></span>{c.name}</b><small>{c.parent?state.categories.find((p:any)=>p.id===c.parent)?.name:'Category'}</small></div>{#if c.archived}<span class="status-chip neutral">Archived</span>{/if}{@render editAction('Category',c)}</div>{:else} {#if categoryQuery.trim()}<NataState kind="filtered" title="No matching categories" message="Coba nama kategori lain." label="Clear search" action={()=>categoryQuery=''}/>{:else}<NataState kind="empty" title="No categories yet" message="Gunakan Add category untuk mengelompokkan transaksi."/>{/if}{/each}
    </section>
    <div class="settings-other"><section class="panel"><div class="panel-head"><h2>Yearly forecast schedules</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Year schedule')}>Add year</button>{/if}</div>
     {#each state.yearSchedules??[] as schedule}<div class="activity"><div class="transname"><b>{schedule.year}</b><small>Salary day {schedule.payday}{schedule.investment_monthly?' · Investment allocation '+money(schedule.investment_monthly):''}</small></div><b>{money(schedule.salary)}</b>{@render editAction('Year schedule',schedule)}</div>
     {:else}<p class="sub">Atur tanggal gaji, kontribusi arisan, dan alokasi investasi per tahun.</p>{/each}
    </section>
    <section class="panel inset"><div class="panel-head"><h2>Financial settings</h2>{#if !state.snapshot}<button class="primary" onclick={()=>open('Setting version')}>New setting version</button>{/if}</div>{#if placement==='inline'&&form==='Setting version'}{@render inlineEditor()}{/if}
     {#each state.settings??[] as item}<div class="activity"><div class="transname"><b>{item.name}</b><small>Effective {item.effective}</small></div><b>{item.value}</b></div>
     {:else}<p class="sub">Atur ambang anggaran dan batas kas sesuai kebutuhan.</p>{/each}
    </section></div></div>
   {:else}
    {#if page==='More'}
     <div class="more-directory">{#each workspaceGroups as group}
      <section><h2>{group.label}</h2>{#each group.items.filter(item=>!['Overview','Dashboard','Transactions'].includes(item)) as item}
       <button onclick={()=>go(item)}><Icon name={navIcons[item]} size={22}/><span>{item}</span><Icon name="next" size={16}/></button>
      {/each}</section>
     {/each}</div>
    {:else}
    <Guide ongo={go}/>
    {/if}
   {/if}
   {:else if !error}{@render reportLoading('Loading Moneybook…')}{/if}
  </div>
  {/key}
 </main>
 {#if state}
  <div class="mobile-dock">
   <nav class="bottom-nav" aria-label="Mobile navigation">
    {#each [['Overview','Home','home'],['Transactions','Activity','transactions'],['Dashboard','Insights','reports'],['More','More','more']] as [route,title,icon]}
     {#if route==='Dashboard'&&!snapshotReadOnly}
      <button class="dock-add" aria-label="Quick add" onclick={()=>open('Transaction')}><span><Icon name="add" size={22}/></span>Add</button>
     {/if}
     <button aria-current={page===route?'page':route==='More'&&!directMobileRoutes.includes(page)?'location':undefined} aria-expanded={route==='More'?moreOpen:undefined} onclick={()=>route==='More'?openMore():go(route)} aria-haspopup={route==='More'?'dialog':undefined}><span><Icon name={icon} size={22}/></span>{title}</button>
    {/each}
   </nav>

  </div>
 {/if}
</div>


{#snippet editAction(kind:string,item:any)}
 <button type="button" class="edit-action" aria-label="Edit" title={'Edit '+(item.name??item.title??kind)} onclick={()=>open(kind,item)}><Icon name="edit" size={18}/></button>
{/snippet}
{#snippet reportLoading(message:string)}
 <NataState kind="loading" title={message} message="Menyiapkan laporan keuanganmu." full/>
{/snippet}
{#snippet budgetRow(b:any,compactRow:boolean,hidden=false)}
 <button class={["budget-row",{"compact-budget":compactRow}]} onclick={()=>drillCategory(b.category)}>
  <span class="identity-icon"><Icon name={categoryGlyph(b.category,state)} size={21}/></span>
  <span class="budget-row-content">
   <span class="budget-row-top"><strong>{b.name}</strong><b><span>{hidden?amountMask:compactRow?whole(b.spent):money(b.spent)}</span> / <span>{hidden?amountMask:compactRow?whole(b.amount):money(b.amount)}</span></b></span>
   <small class={['budget-status',budgetTone(b,state)]}>{budgetStatus(b,state)}
    {#if budgetStatus(b,state)==='Overspent'} · {displayMoney(exact(amount(b.spent)-amount(b.amount)),hidden)} over budget
    {:else if b.mode==='daily'&&budgetStatus(b,state)==='Over pace'} · {displayMoney(exact(amount(b.spent)-amount(b.accrued)),hidden)} over
    {:else if b.mode==='daily'} · {displayMoney(b.safe,hidden)} available
    {:else if b.due_date} · {b.due_date}{/if}</small>
   {#if !hidden}<span class="budget-meter">
    <progress class={budgetTone(b,state)} max="100" value={pct(b.spent,b.amount)} aria-label={b.name+' budget used'} aria-valuetext={money(b.spent)+' spent of '+money(b.amount)+(b.mode==='daily'?', planned allowance '+money(b.accrued):'')}></progress>
    {#if b.mode==='daily'&&amount(b.amount)>0n}<i style:left={pct(b.accrued,b.amount)+'%'} title={'Planned allowance '+money(b.accrued)}></i>{/if}
   </span>{/if}
  </span>
 </button>
 {#if page==='Monthly Budget'&&state.categories.some(c=>c.id==='FDLY'&&c.budget_pool===b.category)}
  <div class="pool"><small>Shared Meals allowance · Daily</small>
   {#each [b.category,'FDLY'] as id}
    <button onclick={()=>drillCategory(id)}><span>{id==='FDLY'?state.categories.find(c=>c.id===id).name:'Direct Meals'}</span><b>{money(state.subcategoryShare.find(c=>c.category===id)?.spent??'0')}</b></button>
   {/each}
  </div>
 {/if}
{/snippet}
{#snippet budgets()}
 {#each state.budgets as b}{@render budgetRow(b,false)}
 {:else}<div class="nata-note"><PocketArt pose="calendar"/><p class="sub">Belum ada anggaran untuk periode ini.</p></div>{/each}
{/snippet}
{#snippet inlineEditor()}
 <section class="panel editor-workspace inline-workspace" aria-label={form}>{@render editor()}</section>
{/snippet}
{#snippet transactionDetail(variant:string)}
     {@const row=journalRow(selectedTransaction,state)}
     <section class={["panel","transaction-detail",variant]} aria-label="Transaction details">
      {#if variant==='desktop-detail'}
       <div class="detail-head"><h2>Transaction details</h2><button aria-label="Close" onclick={()=>toggleTransaction(null)}><Icon name="close"/></button></div>
       <h3>{row.title}</h3>
       <p class="detail-amount">{row.display}</p>
      {/if}
      <dl class="positions">
       <div><dt>Date</dt><dd>{activityDay.format(new Date(selectedTransaction.day+'T00:00Z'))}</dd></div>
       <div><dt>Type</dt><dd>{label(selectedTransaction.details?.action??selectedTransaction.kind)}</dd></div>
       {#if variant==='desktop-detail'&&row.account}<div><dt>Account</dt><dd>{row.account}</dd></div>{/if}
       {#if selectedTransaction.plan}<div><dt>Plan</dt><dd>{state.plans.find((p:any)=>String(p.id)===String(selectedTransaction.plan))?.name??selectedTransaction.plan}</dd></div>{/if}
       {#if String(selectedTransaction.amount).split('.')[1]?.replace(/0+$/,'').length>2}<div><dt>Exact IDR</dt><dd>{selectedTransaction.amount}</dd></div>{/if}
       <div><dt>Budget expense</dt><dd>{money(selectedTransaction.spending)}</dd></div>
       <div><dt>Income</dt><dd>{money(selectedTransaction.earnings)}</dd></div>
       {#if ['split','receipt'].includes(selectedTransaction.details?.action)}<div><dt>Recoverable</dt><dd>{money(selectedTransaction.details.recoverable)}</dd></div>{/if}
      </dl>
      <div class="detail-actions">
       {#if variant==='inline-detail'}<button class="link" onclick={()=>toggleTransaction(null)}>Close</button>{/if}
       {#if selectedTransaction.details?.action==='receipt'}<button class="primary" onclick={()=>go('Receivables')}>Open split receipts</button>
       {:else if selectedTransaction.details?.goal&&selectedTransaction.kind==='transfer'&&!selectedTransaction.details.reverses}
        <button class="link" onclick={()=>go('Accounts')}>Review in Accounts</button>
       {:else if selectedTransaction.details?.goal||selectedTransaction.details?.trade||selectedTransaction.details?.slot||selectedTransaction.details?.claim||selectedTransaction.details?.action||selectedTransaction.details?.reverses||selectedTransaction.kind.startsWith('investment_')&&(selectedTransaction.details?.units||selectedTransaction.details?.fraction)||selectedTransaction.kind==='interest'&&selectedTransaction.details?.asset_account}
        <small>Periksa riwayat di fitur asal.</small>
       {:else}<button class="primary" onclick={()=>open('Transaction',selectedTransaction)}><Icon name="edit" size={17}/>Edit</button>{/if}
      </div>
     </section>
{/snippet}
{#snippet ledgerLine(t:any,row:ReturnType<typeof journalRow>,preview=false,hidden=false)}
 <span class="ledger-symbol" data-symbol={row.icon}><Icon name={row.icon} size={21}/></span>
 <span class="ledger-description">
  <span class="transaction-title" id={preview?undefined:'row-'+t.id}>{row.title}</span>
  <span class="ledger-meta" id={preview?undefined:'meta-'+t.id}>
   <span>{preview?dateText(t.day)+' · ':''}{row.category}</span>{#if !preview&&row.account}<span class="ledger-account">{row.account}</span>{/if}
   {#if ['split','receipt'].includes(t.details?.action)}<span class="recoverable">{displayMoney(t.details.recoverable,hidden)} recoverable</span>{/if}
  </span>
 </span>
 <span class={["ledger-value",{inflow:row.inflow}]} id={preview?undefined:'amount-'+t.id}>{hidden?amountMask:row.display}</span>
{/snippet}
{#snippet activity(items:any[],hidden=false)}
 {#each items as t}
  {@const row=journalRow(t,state)}
  <div class="activity activity-preview">{@render ledgerLine(t,row,true,hidden)}</div>
 {:else} {#if activityLoading}<NataState kind="loading" title="Loading activity…"/>
  {:else if activityError}<NataState kind="error" message={activityError} label="Retry transactions" action={()=>list()}/>
  {:else}<button class="link" onclick={()=>state.accounts.length?open('Transaction'):go('Accounts')}>{state.accounts.length?'Record first transaction':'Set up account'} →</button>{/if}{/each}
{/snippet}
<dialog bind:this={accountSheet} class="entry-dialog account-sheet" aria-label="Account details" oncancel={event=>{event.preventDefault();closeAccount()}}>
 {#if selectedAccount}
  {#each state.accounts.filter(a=>a.id===selectedAccount) as a (a.id)}
   <div class="editor-header"><h2 tabindex="-1">{a.name}</h2><AmountVisibility hidden={hiddenAmounts.Accounts} toggle={()=>toggleAmounts('Accounts')}/><button aria-label="Close" class="close" onclick={closeAccount}><Icon name="close"/></button></div>
   <div class="cash-line">{a.kind==='investment'?'Cost basis':'Book balance'} · <b>{accountMoney(a.balance)}</b></div>
   <button class="link reveal" onclick={()=>{closeAccount();showHistory('account',a.id)}}>View transactions</button>
   {#if checkable(a)}<Reconcile {a} data={state} {api} money={accountMoney} amountsHidden={hiddenAmounts.Accounts} {load} {notify}/>{/if}
  {/each}
 {/if}
</dialog>
<dialog bind:this={moreSheet} class="entry-dialog more-sheet" aria-label="More destinations" oncancel={event=>{event.preventDefault();closeMore()}}>
 <div class="more-sheet-body">
  <div class="panel-head"><h2 tabindex="-1">More</h2><button class="quiet" onclick={()=>closeMore()}>Close</button></div>
  {#each workspaceGroups as group}
   <section><h3>{group.label}</h3><div class="more-sheet-links">
    {#each group.items.filter(item=>!['Overview','Dashboard','Transactions'].includes(item)) as item}
     <button aria-current={page===item?'page':undefined} onclick={()=>chooseMore(item)}><Icon name={navIcons[item]} size={23}/><span>{item}</span><Icon name="next" size={16}/></button>
    {/each}
   </div></section>
  {/each}
 </div>
</dialog>
<dialog bind:this={dialog} aria-label={form} class="entry-dialog" oncancel={event=>{event.preventDefault();closeEditor()}}>
 {#if placement==='drawer'||!placement&&form}<div inert={placement!=='drawer'}>{@render editor()}</div>{/if}
</dialog>
<svelte:window onkeydown={event=>{
 if(event.key==='Escape'&&!event.defaultPrevented&&['inline','page'].includes(placement))closeEditor();
}}/>
<div class="save-toast" role="status" aria-atomic="true">{#if toast}{#key toast}<PocketArt pose={toast.startsWith('Draft')?'ledger':'celebrate'} eager/>{/key}{/if}{toast}</div>

{#snippet editor()}
 <form class="modal" onsubmit={save}>
  <div class="editor-header"><button aria-label="Close" class="close" type="button" onclick={()=>closeEditor()} disabled={saving}><Icon name="close" size={21}/></button>
  <h2 tabindex="-1">{form==='Transaction'?(editing?'Edit transaction':'Quick entry'):form==='Receivable'?receivableTitles[entry.action]??'Receivable':form==='Category'?(editing?'Edit category':'Add category'):form}</h2></div>
  {#if maskedAccountEdit}
   <p class="sub">Tampilkan nominal untuk melihat dan mengubah nilai yang sudah tersimpan.</p>
   <button type="button" class="quiet" onclick={()=>toggleAmounts(amountScope!)}>Show amounts</button>
  {:else if form==='Transaction'}
   <Choice label="Type" bind:value={entry.kind} options={kinds.map(k=>option(k,label(k)))}/>
   {#if placement==='drawer'&&both.includes(entry.kind)}<button type="button" class="quiet" onclick={moveToPage}>Open full editor</button>{/if}
   <PeriodPicker label="Date" today={state.today} bind:value={entry.date} required/>
   <label>Description<input bind:value={entry.note} maxlength="300" placeholder="What was it for?"></label>
   <AmountKeypad label={entry.kind==='investment_sell'?'Net sale proceeds (IDR)':entry.kind==='investment_buy'?'Cash paid, including fees (IDR)':'Amount (IDR)'} bind:value={entry.amount}/>
   {#if entry.kind==='investment_sell'}<label>Cost basis sold (IDR)<input required bind:value={entry.cost_basis} inputmode="decimal" pattern="[0-9]+([.][0-9]+)?"></label>{/if}
   {#if out.includes(entry.kind)}<Choice label="From account" bind:value={entry.from} options={[option('','Choose account'),...accountsFor(state)]}/>{/if}
   {#if !out.includes(entry.kind)||both.includes(entry.kind)}<Choice label="To account" bind:value={entry.to} options={[option('','Choose account'),...accountsFor(state)]}/>{/if}
   {#if ['income','dividend','interest'].includes(entry.kind)}
    <Choice label="Income category" bind:value={entry.category} options={[option('','Uncategorized'),...categoriesFor(state)]}/>
   {/if}
   {#if ['dividend','interest'].includes(entry.kind)}
    <Choice label="Related investment" bind:value={entry.asset_account} options={[option('','Choose if known'),...optionsFor(investmentAccounts)]}/>
   {/if}
   {#if ['investment_buy','investment_sell','dividend','interest'].includes(entry.kind)}
    <label>Fees already included<input bind:value={entry.fees} inputmode="decimal"></label><label>Taxes already included<input bind:value={entry.taxes} inputmode="decimal"></label>
    {#if both.includes(entry.kind)}<label>Units (optional)<input bind:value={entry.units} inputmode="decimal"></label>{/if}
   {/if}
   {#if spend.includes(entry.kind)}<Choice label="Category" bind:value={entry.category} options={[option('','Choose category'),...categoriesFor(state)]}/>
    <fieldset class="radio-options compact"><legend>Budget scope</legend>{#each [['Monthly','Routine'],['Annual','Annual']] as [value,title]}
     <label><input type="radio" name="budget-scope" bind:group={entry.scope} {value}/><span>{title}</span></label>
    {/each}</fieldset>
    <Choice label="Event or annual plan" bind:value={entry.plan} options={[option('','No linked plan'),...optionsFor(state.plans)]}/>{/if}
  {:else if form==='Receivable'}
   <p class="sub">{entry.action==='split'?'Bagian yang akan diganti menjadi piutang. Sisanya masuk anggaran pengeluaran.':entry.action==='collect'?'Pembayaran menambah kas dan mengurangi piutang.':entry.action==='write_off'?'Penghapusan mengurangi aset piutang.':entry.action==='opening'?'Catat piutang yang sudah ada sebelum mulai melacak.':'Pinjaman memindahkan kas ke piutang.'}</p>
   {#if !editing?.id}
    <label>Person<input required maxlength="120" placeholder="Name of counterparty" bind:value={entry.person}></label>
    <PeriodPicker label="Due date" today={state.today} bind:value={entry.due}/>
    <label class="check"><input type="checkbox" bind:checked={entry.forecast}> Show in optional collection scenario</label>
   {:else}<p class="claim-person"><strong>{editing.name}</strong> · {money(editing.outstanding)} outstanding</p>{/if}
   <PeriodPicker label="Date" today={state.today} bind:value={entry.date} required/>
   <label>{entry.action==='split'?'Total paid (IDR)':'Amount (IDR)'}<input required inputmode="decimal" pattern="[0-9]+([.][0-9]+)?" bind:value={entry.amount}></label>
   {#if !['opening','write_off'].includes(entry.action)}
    <Choice label={entry.action==='collect'?'Received into':'Paid from'} bind:value={entry.account} options={[option('','Choose account'),...optionsFor(byKind(entry.action==='split'?['cash','bank','wallet','credit']:['cash','bank','wallet']).filter((a:any)=>!a.archived))]}/>
   {/if}
   {#if entry.action==='split'}
    <label>Recoverable amount (IDR)<input required inputmode="decimal" pattern="[0-9]+([.][0-9]+)?" bind:value={entry.recoverable}></label>
    <Choice label="Expense category" bind:value={entry.category} options={[option('','Choose if there is a personal share'),...categoriesFor(state)]}/>
    <Choice label="Event or annual plan" bind:value={entry.plan} options={[option('','Routine spending'),...optionsFor(state.plans)]}/>
   {/if}
   <label>Description<input maxlength="300" bind:value={entry.note}></label>
  {:else if form==='Collection schedule'}
   <PeriodPicker label="Due date" today={state.today} bind:value={entry.due}/>
   <label class="check"><input type="checkbox" bind:checked={entry.forecast}> Show in optional collection scenario</label>
   <p class="sub">Perkiraan penagihan tidak menambah saldo kas aktual.</p>
  {:else if form==='Budget version'}
   <p class="sub">Riwayat anggaran tetap tersimpan.</p>
   <Choice label="Category" bind:value={entry.category} options={[option('','Choose category'),...categoriesFor(state).filter(c=>c.value!=='FDLY')] }/>
   <PeriodPicker label="Effective date" today={state.today} bind:value={entry.effective} required/>
   <label>Amount (IDR)<input required inputmode="decimal" bind:value={entry.amount}></label>
   <fieldset class="radio-options"><legend>Budget method</legend>{#each budgetMethods as method}
    <label data-value={method.value}><input type="radio" name="budget-method" bind:group={entry.mode} value={method.value}/><span><strong>{method.label}</strong><small>{method.help}</small></span></label>
   {/each}</fieldset>
  {:else if form==='Plan'}
   <label>Name<input required bind:value={entry.name}></label><PeriodPicker label="Starts" today={state.today} bind:value={entry.starts} required/><PeriodPicker label="Ends" today={state.today} bind:value={entry.ends} required/><label>Budget (IDR)<input required inputmode="decimal" bind:value={entry.budget}></label><IconPicker scope="plan" label="Purpose icon" bind:value={entry.icon_key} fallback={planIcon({kind:entry.kind})}/>{#if entry.kind==='event'}<label class="check"><input type="checkbox" bind:checked={entry.pause_daily}> Pause daily budgets during event</label>{/if}
  {:else if form==='Account'}
   <label>Name<input required bind:value={entry.name}></label><Choice label="Account type" disabled={!!editing} bind:value={entry.kind} onchange={()=>{if(entry.icon_key&&!permitsIcon(entry.kind==='investment'?'asset':'account',entry.icon_key))entry.icon_key=null}} options={[...['bank','cash','wallet','credit','investment','arisan'].map(k=>option(k,k==='arisan'?'Savings Circle':label(k)))]}/>
   <IconPicker scope={entry.kind==='investment'?'asset':'account'} label={entry.kind==='investment'?'Asset icon':'Account icon'} bind:value={entry.icon_key} fallback={accountIcon({kind:entry.kind})}/>
   {#if ['bank','cash','wallet'].includes(entry.kind)&&investmentAccounts.length}
    <Choice label="Linked portfolio for broker cash" bind:value={entry.broker_for} options={[option('','None'),...optionsFor(investmentAccounts)]}/>
   {/if}
   {#if entry.kind==='credit'}<label>Credit limit<input inputmode="decimal" bind:value={entry.credit_limit}></label><label>Statement day<input type="number" min="1" max="31" bind:value={entry.statement_day}></label><label>Due day<input type="number" min="1" max="31" bind:value={entry.due_day}></label>{/if}<label class="check"><input type="checkbox" bind:checked={entry.archived}> Archive account</label>
  {:else if form==='Opening balance'}
   <p class="sub">Saldo awal membuat jurnal. Untuk memeriksa saldo, buka Balance Check.</p>
   <Choice label="Account" bind:value={entry.account} options={[...accountsFor(state)]}/>
   <PeriodPicker label="Opening date" today={state.today} bind:value={entry.date} required/>
   <label>Opening balance (debt as negative)<input required inputmode="decimal" bind:value={entry.amount}></label>
  {:else if form==='Market valuation'}
   <Choice label="Investment account" bind:value={entry.account} options={[...optionsFor(investmentAccounts)]}/>
   <PeriodPicker label="Date" today={state.today} bind:value={entry.date} required/><label>Market value (IDR)<input required inputmode="decimal" bind:value={entry.value}></label><label>Units<input inputmode="decimal" bind:value={entry.units}></label><label class="check"><input type="checkbox" bind:checked={entry.verified}> Verified against statement</label>
  {:else if form==='Balance snapshot'}
   <Choice label="Account" bind:value={entry.account} options={[...accountsFor(state)]}/><PeriodPicker label="Date" today={state.today} bind:value={entry.date} required/><label>Reported balance (debt as negative)<input required inputmode="decimal" bind:value={entry.amount}></label><label class="check"><input type="checkbox" bind:checked={entry.verified}> Verified against statement</label>
  {:else if form==='Year schedule'}
   <label>Year<input type="number" required min="2000" max="2100" disabled={!!editing} bind:value={entry.year}></label>
   <label>Monthly net salary<input inputmode="decimal" required bind:value={entry.salary}></label>
   <label>Payday<input type="number" min="1" max="31" required bind:value={entry.payday}></label>
   <Choice label="Salary category" bind:value={entry.salary_category} options={[option('','Choose category'),...categoriesFor(state)]}/>
   <label>Savings Circle contribution<input inputmode="decimal" bind:value={entry.arisan_amount}></label>
   <label>Savings Circle interval in months<input type="number" min="1" max="12" bind:value={entry.arisan_interval}></label>
   <label>Savings Circle first month<input type="number" min="1" max="12" bind:value={entry.arisan_first_month}></label>
   <label>Savings Circle last month<input type="number" min="1" max="12" bind:value={entry.arisan_last_month}></label>
   <label>Savings Circle due day<input type="number" min="1" max="31" bind:value={entry.arisan_day}></label>
   <label>Monthly investment allocation<input inputmode="decimal" bind:value={entry.investment_monthly}></label>
  {:else if form==='Annual cap'}
   <label>Year<input type="number" required min="2000" max="2100" disabled={!!editing} bind:value={entry.year}></label>
   <Choice label="Category" disabled={!!editing} bind:value={entry.category} options={[option('','Choose category'),...categoriesFor(state)]}/>
   <label>Annual cap (IDR)<input inputmode="decimal" required bind:value={entry.amount}></label>
   <PeriodPicker label="Target payment date" today={state.today} bind:value={entry.date}/>
  {:else if form==='Savings Circle slot'}
   <Choice label="Savings Circle account" disabled={!!editing} bind:value={entry.account} options={[...optionsFor(savingsAccounts)]}/>
   <label>Slot name<input required bind:value={entry.name}></label><PeriodPicker label="Payout date" today={state.today} bind:value={entry.payout_due}/>
   <label>Payout right (IDR)<input inputmode="decimal" bind:value={entry.payout_right}></label><label>Opening contributions<input inputmode="decimal" bind:value={entry.opening_paid}></label><label>Opening payouts<input inputmode="decimal" bind:value={entry.opening_received}></label>
  {:else if form==='Category'}
   <label>Name<input required bind:value={entry.name}></label>
   <Choice label="Parent category" disabled={!!editing} bind:value={entry.parent} options={[option('','None'),...optionsFor(state.categories.filter((c:any)=>!c.parent&&!c.archived))]}/>
   <IconPicker scope="category" bind:value={entry.icon_key} fallback={categoryIcon({name:entry.name})}/>
   <PeriodPicker label="Effective date" today={state.today} bind:value={entry.effective} required/>
   <label class="check"><input type="checkbox" bind:checked={entry.archived}> Archive category</label>
  {:else if form==='Setting version'}
   <Choice label="Setting" bind:value={entry.name} options={[...['Warning Threshold','Critical Threshold','Budget Limit','Emergency Reserve Months','Valuation Max Age (days)','Minimum Cash Floor (Rp)','Essential Monthly Expenses (Rp)'].map(k=>option(k,k))]}/>
   <PeriodPicker label="Effective date" today={state.today} bind:value={entry.effective} required/><label>Value<input required inputmode="decimal" bind:value={entry.value}></label>
  {:else if form==='Forecast item'}
   <label>Description<input required bind:value={entry.title}></label><PeriodPicker label="Date" today={state.today} bind:value={entry.date} required/><label>Amount (negative for outflow)<input required inputmode="decimal" bind:value={entry.amount}></label><Choice label="Savings Circle slot" bind:value={entry.arisan_slot} options={[option('','None'),...optionsFor(state.arisanSlots??[])]}/><label>Obligation reference<input bind:value={entry.reserve_key} placeholder="salary, card:ID or event:ID"/></label>
   <Choice label="Reserve for plan" bind:value={entry.reserve_plan} options={[option('','None'),...optionsFor(state.plans)]}/><div class="settlement-match">
    <button type="button" class="quiet" onclick={findMatches}>Find matching transaction</button>
    {#if entry.settled_by}<button type="button" class="quiet" onclick={()=>entry.settled_by=''}>Remove link</button>{/if}
    {#if matchesStatus}<p role="status">{matchesStatus}</p>{/if}
    {#if matches.length}
     <Choice label="Matched transaction" bind:value={entry.settled_by} options={matches}/>
    {:else if entry.settled_by}<p class="sub">Linked transaction #{entry.settled_by}</p>{/if}
   </div><label class="check"><input type="checkbox" bind:checked={entry.optional}> Optional scenario</label>
  {/if}
  {#if form==='Receivable'&&entry.action==='write_off'}
   <label class="check"><input type="checkbox" bind:checked={writeOffConfirmed}/> Confirm write-off. The original journal remains in history.</label>
  {/if}
  {#if formError}<NataState kind="error" message={formError}/>{/if}
  {#if form==='Category'}<button class="quiet" type="button" disabled={saving} onclick={()=>closeEditor()}>Cancel</button>{/if}
  {#if !maskedAccountEdit}<button class="primary submit" disabled={saving||state.snapshot}>{saving?'Saving…':form==='Transaction'?'Save transaction':'Save'}</button>{/if}
 </form>
{/snippet}

<style>
 .amount-title{display:flex;align-items:center;gap:4px;min-width:0}
 .snapshot-bar label{display:flex;align-items:center;gap:8px}
 .snapshot-bar{margin-bottom:12px}
 .snapshot-bar label{font-size:13px;font-weight:600;color:var(--ink)}
 .snapshot-bar select{border:1px solid var(--line);background:var(--surface);color:var(--brand);border-radius:12px;min-height:44px;font-size:14px;font-weight:650;padding:0 8px}
</style>
