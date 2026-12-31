import type { PGlite } from '@electric-sql/pglite';
import { readFile } from 'node:fs/promises';
import { makeApp } from './app.ts';

type Action = Record<string, unknown>;
type Rule = [id:string,name:string,group:string,mode:string,amount:number,essential:number,due?:number,pool?:string];
type Event = [id:string,name:string,start:string,end:string,pay:string,amount:number,category:string,pause:boolean];

export interface SimulationConfig {
 firstMonth: string;
 lastMonth: string;
 closingCash: string;
 closingDebt: number;
 creditLimit: number;
 salary: number;
 payday: number;
 essential: number;
 circleOpening: number;
 circleContribution: number;
 optional: [date:string,name:string,amount:number][];
 rules: Rule[];
 events: Event[];
 education: number;
 portfolio: [basis:string,market:string][];
}

const dateOf=(month:string,day:number)=>month+'-'+String(day).padStart(2,'0');
const lastDay=(month:string)=>new Date(Date.UTC(+month.slice(0,4),+month.slice(5),0)).getUTCDate();
const cents=(amount:string|number)=>BigInt(Math.round(Number(amount)*100));
const money=(value:bigint)=>`${value<0n?'-':''}${(value<0n?-value:value)/100n}.${String((value<0n?-value:value)%100n).padStart(2,'0')}`;

export async function seedSimulation(db:PGlite, config:SimulationConfig, cutoff:string) {
 await db.transaction(async transaction=>{
  await transaction.query('create table if not exists simulation_seed (cutoff date primary key)');
  const {rows}=await transaction.query<{cutoff:string}>('select cutoff::text cutoff from simulation_seed');
  if(rows.length){
   if(rows.length!==1||rows[0].cutoff!==cutoff)throw Error('Simulation store belongs to another cutoff');
   return;
  }
  await replaySimulation(transaction,config,cutoff);
  await transaction.query('insert into simulation_seed values ($1)',[cutoff]);
 });
}

async function replaySimulation(db:Pick<PGlite,'query'>, config:SimulationConfig, cutoff:string) {
 const {firstMonth,lastMonth,rules,events,portfolio}=config;
 const start=dateOf(firstMonth,1);
 const firstClose=dateOf(firstMonth,lastDay(firstMonth));
 if(cutoff<start||cutoff>dateOf(lastMonth,lastDay(lastMonth))) throw new Error('Cutoff outside simulation');
 type QueryRow=Record<string,string>;
 const query=async(sql:string,args:unknown[]=[]) => (await db.query<QueryRow>(sql,args)).rows;
 const commands:{date:string; run:()=>Promise<unknown>}[]=[];
 const at=(date:string,run:()=>Promise<unknown>)=>commands.push({date,run});
 const post=async (ref:string,p:Action) => (await query("select record_transaction($1::jsonb,'demo',$2) id",[JSON.stringify(p),ref]))[0].id;
 const wealth=async (ref:string,p:Action) => (await db.query<{result:Record<string,string>}>('select wealth_command($1::jsonb,$2,$3::date) result',[JSON.stringify(p),ref,cutoff])).rows[0].result;
 const mark=(account:string,date:string,value:string,exit:number)=>query(
  "insert into valuations(account,on_date,value,verified,method,exit_cost) values($1,$2,$3,true,'market',$4)",[account,date,value,exit]);
 const tx=(date:string,ref:string,kind:string,amount:number|string,fields:Action)=>{
  at(date,()=>post(ref,{date,kind,amount:String(amount),...fields}));
 };
 const expense=(date:string,category:string,amount:number,from='bank',extra:Action={})=>
  tx(date,`expense:${date}:${category}:${extra.note??extra.plan??''}`,'expense',amount,{category,from,...extra});
 const balance=async (account:string) => cents((await query(
  'select coalesce(sum(delta),0)::text balance from postings where account=$1',[account]))[0].balance);

 // Apply the cutoff to legacy views and write validators inside this disposable database.
 const clock=`timestamp '${cutoff} 23:59:59'`;
 const localNow=/now\(\)\s+AT TIME ZONE\s+'Asia\/Jakarta'(?:::text)?|timezone\('Asia\/Jakarta'(?:::text)?,\s*now\(\)\)/gi;
 const views=['account_balances','investment_returns','investment_cash_returns','receivable_overview','annual_cap_progress','category_directory'];
 for(const view of views){
  const [{definition}]=await query('select pg_get_viewdef($1::regclass) definition',[view]);
  const dated=definition.replace(localNow,clock);
  if(dated===definition)throw new Error('Simulation view clock changed: '+view);
  await query('create or replace view '+view+' as '+dated);
 }
 for(const signature of ['record_receivable(jsonb,text)','record_split_receipt(jsonb,text)','forecast_match_guard()']){
  const [{definition}]=await query('select pg_get_functiondef($1::regprocedure) definition',[signature]);
  const dated=definition.replace(localNow,clock);
  if(dated===definition)throw new Error('Simulation validator clock changed: '+signature);
  await query(dated);
 }
 const q=query;
  for(const [id,name,kind] of [
   ['bank','Operating Bank','bank'],['reserve','Savings Bank','bank'],['wallet','Everyday Wallet','wallet'],
   ['card','Everyday Credit Card','credit'],['arisan','Community Savings Circle','arisan'],
   ['asset-a','Illustrative Equity Basket','investment'],['asset-b','Illustrative Metal Fund','investment'],
   ['deposit','Illustrative Term Deposit','investment']
  ]) await q('insert into accounts(id,name,kind,credit_limit,statement_day,due_day) values($1,$2,$3,$4,$5,$6)',
   [id,name,kind,id==='card'?config.creditLimit:null,id==='card'?1:null,id==='card'?17:null]);
  const category=(id:string,name:string,parent?:string)=>q('insert into categories(id,name,parent) values($1,$2,$3) on conflict do nothing',[id,name,parent??null]);
  for(const [id,name] of [['Food & Beverage','Food & Beverage'],['Groceries','Groceries'],['Bills','Bills'],
   ['Transport','Transport'],['Family','Family'],['Lifestyle','Lifestyle']]) await category(id,name);
  for(const [id,name,group,mode,amount,essential,due,pool] of rules){
   await category(id,name,group);
   await q(`insert into routine_rules(source_id,effective,category,method,unit,quantity,unit_price,baseline,due_day,pool_id,essential_fraction)
    values($1,$2,$1,$3,$4,$5,$6,$7,$8,$9,$10)`,
    [id,start,mode,mode==='daily'?'day':'month',mode==='daily'?30:1,amount,mode==='daily'?amount*30:amount,due??null,pool??null,essential]);
  }
  for(const [id,name] of [['salary','Salary'],['extra','Other Income'],['travel','Travel'],['family-event','Family Event'],
   ['education','Education'],['unplanned','Unplanned'],['SOC','Social'],['HEALTH','Health']]) await category(id,name);
  for(const [id,name,from,to,pay,amount,cat,pause] of events){
   await q(`insert into plans(id,name,kind,starts,ends,budget,pause_daily,source_payment_date,source_annual_category,source_undated)
    values($1,$2,'event',$3,$4,$5,$6,$7,$8,$9)`,[id,name,from||pay,to||pay,amount,pause,pay,cat,!from]);
  }
  const year=+lastMonth.slice(0,4);
  for(const cat of new Set(events.map(event=>event[6]))) await q('insert into annual_caps(year,category,amount) values($1,$2,$3)',
   [year,cat,events.filter(e=>e[6]===cat).reduce((sum,e)=>sum+e[5],0)]);
  await q('insert into annual_caps(year,category,amount) values($1,$2,$3)',[year,'education',config.education]);
  await q(`insert into source_year_settings(year,salary,payday,salary_category,arisan_amount,arisan_interval,arisan_first_month,arisan_last_month,arisan_day)
   values($1,$2,$3,'salary',$4,2,2,12,$3)`,[year,config.salary,config.payday,config.circleContribution]);
  for(const [key,value] of [['Emergency Reserve Months',3],['Essential Monthly Expenses (Rp)',config.essential],
   ['Minimum Cash Floor (Rp)',0],['Valuation Max Age (days)',31],['Reconciliation Max Age (days)',30],
   ['Simulation Salary Delay (days)',7],['Simulation Variable Expense Increase (percent)',10]]) {
   await q('insert into owner_setting_versions values($1,$2,$3::jsonb)',[key,start,String(value)]);
  }
  await q("insert into arisan_slots(id,account,name,opening_paid) values('circle-a','arisan','Community slot',$1)",[config.circleOpening]);

  let month=firstMonth;
  let index=0;
  let decemberCashMovement=0n;
  let decemberCard=0;
  let cardStatement=0;
  // Routine activity is variable. Fixed bills recur on their configured calendar day.
  while(month<=lastMonth){
   const days=lastDay(month);
   tx(dateOf(month,config.payday),'salary:'+month,'income',config.salary,{to:'bank',category:'salary',note:'Monthly salary'});
   if(index===0) decemberCashMovement+=cents(config.salary);
   if(index>0 && cardStatement){
    tx(dateOf(month,17),'pay-card:'+month,'card_payment',cardStatement,{from:'bank',to:'card',note:'Previous statement'});
   }
   let accruedCard=0;
   for(const [id,, ,mode,amount,,due] of rules){
    const purchases=mode==='daily'?Array.from({length:days},(_,i)=>i+1):mode==='fixed'?[Math.min(days,due??1)]:[7,14,21,28];
    for(const day of purchases){
     const date=dateOf(month,day);
     if(mode==='daily' && events.some(e=>e[7] && date>=e[2] && date<=e[3]))continue;
     if(mode==='daily' && (day+index+id.length)%13===0)continue;
     const variation=mode==='fixed'?100:74+(index*13+day*17+id.length*7)%54;
     const cost=mode==='fixed'?amount:Math.max(1,Math.round(amount*variation/(100*(mode==='daily'?1:4))));
     const source=day>1 && mode!=='fixed' && (day+index+id.length)%5===0?'card':'bank';
     const categoryId=id==='MEAL' && (day+index)%5===0?'FDLY':id==='CARE'&&day===14?'SOC':id==='CARE'&&day===21?'HEALTH':id;
     expense(date,categoryId,cost,source,id==='CARE'?{pool:'CARE'}:{});
     if(source==='card')accruedCard+=cost;
     else if(index===0)decemberCashMovement-=cents(cost);
    }
   }
   if(index===0){decemberCard=accruedCard;cardStatement=config.closingDebt;}
   else cardStatement=accruedCard;
   if(index>0 && Number(month.slice(5))%2===0){
    const date=dateOf(month,config.payday);
    at(date,()=>wealth('circle:'+date,{action:'circle_contribute',date,slot:'circle-a',cash:'bank',amount:String(config.circleContribution)}));
   }
   const end=dateOf(month,days);
   const next=new Date(Date.UTC(+month.slice(0,4),+month.slice(5),1)).toISOString().slice(0,7);
   at(end,async()=>{
    const debt=-(await balance('card'));
    await query(`insert into card_statement_estimates(account,as_of,statement_date,statement_due,statement_left,unbilled,unbilled_due,verified)
     values('card',$1,$2,$3,$4,0,$3,false)`,[end,dateOf(next,1),dateOf(next,17),money(debt)]);
   });
   month=next;
   index++;
  }

  const plannedDebt=config.closingDebt-decemberCard;
  if(plannedDebt<0)throw new Error('Opening card debt would be negative');
  const basis=portfolio.reduce((n,[b])=>n+cents(b),0n);
  const bankOpening=cents(config.closingCash)-decemberCashMovement+basis;
  await post('open-bank',{kind:'opening',date:start,to:'bank',amount:money(bankOpening)});
  if(plannedDebt>0)await post('open-card',{kind:'opening',date:start,from:'card',side:'credit',amount:String(plannedDebt)});
  await post('open-circle',{kind:'opening',date:start,to:'arisan',amount:String(config.circleOpening)});
  await wealth('circle-terms',{action:'circle_terms',date:start,slot:'circle-a',effective:start});
  for(const [date,name,amount] of config.optional){
   const key='optional:'+date;
   await q('insert into forecast_items(on_date,title,amount,optional,source_ref) values($1,$2,$3,true,$4)',[date,name,amount,key]);
   at(date,async()=>{
    const id=await post(key,{kind:'income',date,to:'bank',amount:String(amount),category:'extra',note:name});
    await query('update forecast_items set settled_by=$1 where source_ref=$2',[id,key]);
   });
  }
  for(const [id,, , ,pay,amount,cat] of events){
   expense(pay,cat,Math.floor(amount*.68),'bank',{plan:id,note:'Booking'});
   expense(pay,cat,amount-Math.floor(amount*.68),'bank',{plan:id,note:'Remaining payment'});
  }
  expense(`${year}-08-12`,'education',config.education,'bank',{scope:'Annual'});

  for(const [i,[cost,market]] of portfolio.entries()){
   const account=['asset-a','asset-b'][i];
   await wealth('instrument:'+account,{action:'instrument',account,instrument:i===0?'share':'fund',quantity_mode:'units',liquidity:'sale',settlement_days:2});
   await wealth('opening-buy:'+account,{action:'buy',account,date:start,cash:'bank',quantity:'100',amount:cost,fees:'10000'});
   const decemberMark=dateOf(firstMonth,28);
   at(decemberMark,()=>mark(account,decemberMark,market,25000));
   for(let m=1;m<=12;m++){
    // Intentionally omit one observation to exercise stale valuation.
    if(m===5&&i===1)continue;
    const date=`${year}-${String(m).padStart(2,'0')}-28`;
    const fraction=i===0&&m>=7?.7:1;
    const value=money(cents(Number(market)*fraction*(1+(m*13%23-8)/100)));
    at(date,()=>mark(account,date,value,25000));
   }
  }
  await wealth('term-instrument',{action:'instrument',account:'deposit',instrument:'deposit',quantity_mode:'fraction',liquidity:'sale'});
  const goals=[['emergency','Emergency Fund',config.essential*3,true,null],['house','House Fund',68000000,false,`${year+2}-10-01`],
   ['car','Car Fund',33000000,false,`${year+1}-05-20`]] as const;
  for(const [goal,name,target,emergency,due] of goals){
   await wealth('goal:'+goal,{action:'goal',goal,name,target:String(target),emergency,due});
  }
  const assetReserve=[['asset-a','house','60'],['asset-a','car','15'],['asset-b','house','35']];
  for(const [account,goal,quantity] of assetReserve) at(firstClose,()=>wealth('allocation:'+account+':'+goal,
   {action:'allocation',account,goal,quantity,direction:'reserve',date:firstClose}));
  at(firstClose,()=>wealth('reserve-emergency',{action:'allocation',direction:'reserve',date:firstClose,goal:'emergency',account:'bank',quantity:'750000'}));
  at(firstClose,()=>post('wallet-float',{kind:'transfer',date:firstClose,from:'bank',to:'wallet',amount:'350000',note:'Wallet funding'}));

  const april=`${year}-04-05`, maturity=`${year}-10-05`;
  at(`${year}-03-26`,()=>wealth('reserve-emergency-extra',{action:'allocation',direction:'reserve',date:`${year}-03-26`,goal:'emergency',account:'bank',quantity:'4250000'}));
  at(april,async()=>{
   await wealth('term-terms',{action:'deposit',account:'deposit',opened:april,bank:'Example Savings Bank',principal:'5000000',maturity,effective:april,
    annual_rate:'0.04',interest_tax:'0.2',term_year_fraction:'0.5',payout:'separate',rollover:false,early:'allowed',penalty_rate:'0.005',forfeit_interest:true});
   await wealth('term-buy',{action:'buy',account:'deposit',date:april,cash:'bank',quantity:'1',amount:'5000000',goal:'house'});
  });
  let sale:string;
  at(`${year}-07-14`,async()=>{
   const result=await wealth('sale-equity',{action:'sell',account:'asset-a',date:`${year}-07-14`,cash:'bank',quantity:'30',amount:'2800000',
    expected_on:`${year}-07-16`,fees:'12000',taxes:'6000'});
   sale=result.trade??result.journal;
  });
  at(`${year}-07-16`,()=>wealth('settle-equity',{action:'settle',trade:sale,date:`${year}-07-16`}));
  at(maturity,async()=>{
   const redemption=await wealth('redeem-term',{action:'sell',account:'deposit',cash:'bank',date:maturity,quantity:'1',amount:'5000000',expected_on:maturity});
   await wealth('settle-term',{action:'settle',trade:redemption.trade??redemption.journal,date:maturity,interest_amount:'80000',taxes:'20000'});
  });
  tx(`${year}-06-12`,'dividend','dividend',240000,{to:'bank',note:'Net distribution',asset_account:'asset-a'});
  tx(`${year}-02-15`,'delivery-refund','refund',12000,{to:'bank',category:'FDLY',note:'Delivery refund'});
  at(`${year}-11-25`,()=>wealth('partial-circle-payout',{action:'circle_payout',slot:'circle-a',date:`${year}-11-25`,cash:'bank',amount:'1750000'}));

  let splitClaim:string;
  at(`${year}-05-10`,async()=>{
   const date=`${year}-05-10`;
   const payload={merchant:'Illustrative Café',date,account:'card',category:'MEAL',subtotal:'135000',tax:'12000',service:'5000',
    discount:'2000',total:'150000',own:'50000',items:[],people:[{person:'Guest One',amount:'100000'}]};
   const [{id}]=await query('select record_split_receipt($1::jsonb,$2) id',[JSON.stringify(payload),'simulated-receipt']);
   splitClaim=(await query('select c.claim from split_receipt_claims c join split_receipts r on r.id=c.receipt where r.journal=$1',[id]))[0].claim;
  });
  // Include the additional card charge in the following statement payment.
  tx(`${year}-06-17`,'split-card-payment','card_payment',150000,{from:'bank',to:'card',note:'Shared check on statement'});
  for(const [action,date,amount] of [['collect',`${year}-06-08`,'45000'],['write_off',`${year}-09-12`,'15000']]){
   at(date,()=>query('select record_receivable($1::jsonb,$2)',[JSON.stringify({action,claim:splitClaim,amount,date,account:'bank'}),'split:'+action]));
  }

  const reconDate=`${year}-08-16`;
  at(reconDate,async()=>{
   const observation={ref:'recon-aug',account:'bank',observedAt:reconDate+'T23:59:59+07:00',currency:'IDR',
    measure:'posted',observed:money((await balance('bank'))-cents(37500)),source:'statement_import',verified:true};
   await query('select reconciliation_record($1::jsonb,$2)',[JSON.stringify(observation),cutoff]);
  });
  at(`${year}-08-17`,()=>query('select reconciliation_correct($1::jsonb,$2)',[JSON.stringify({
   ref:'recon-aug-correction',action:'record',reason:'Confirmed missing statement debit',evidence:'Synthetic statement line 17',
   verified:true,transaction:{kind:'expense',date:reconDate,amount:'37500',from:'bank',category:'unplanned'}
  }),cutoff]));

  for(const command of commands.sort((a,b)=>a.date.localeCompare(b.date))){
   if(command.date<=cutoff)await command.run();
  }
  await addOutstandingForecast(query,cutoff,config.education,year);

}

async function addOutstandingForecast(
 query:(sql:string,args?:unknown[])=>Promise<Record<string,string>[]>, cutoff:string, education:number, year:number,
) {
 const [{next_day,next_payment,later_payment,month_start}]=await query(`select
  ($1::date+1)::text next_day,date_trunc('month',$1::date)::date::text month_start,
  (date_trunc('month',$1::date)+interval '16 days')::date::text next_payment,
  (date_trunc('month',$1::date)+interval '1 month 16 days')::date::text later_payment`,[cutoff]);
 const [card]=await query(`select
   greatest(0,-coalesce(sum(delta) filter(where p.on_date<$1::date or j.kind='card_payment'),0))::text statement,
   greatest(0,-coalesce(sum(delta),0))::text debt
   from postings p join journals j using(id) where p.account='card'`,[month_start]);
 const pastDue=next_payment<=cutoff;
 const due=cents(card.statement);
 const debt=cents(card.debt);
 const statement=due<debt?due:debt;
 const unbilled=debt-statement;
 for(const [date,amount,key,title] of [
  [pastDue?next_day:next_payment,statement,'card:card','Estimated statement payment'],
  [later_payment,unbilled,statement>0n?'card-unbilled:card':'card:card','Estimated unbilled payment']
 ] as const){
  if(amount<=0n)continue;
  await query('insert into forecast_items(on_date,title,amount,optional,reserve_key) values($1,$2,$3,false,$4)',
   [date,title,money(-amount),key]);
 }
 await query(`insert into card_statement_estimates(account,as_of,statement_date,statement_due,statement_left,unbilled,unbilled_due,verified)
  values('card',$1,$2,$3,$4,$5,$6,false) on conflict(account,as_of) do update
  set statement_date=excluded.statement_date,statement_due=excluded.statement_due,
    statement_left=excluded.statement_left,unbilled=excluded.unbilled,unbilled_due=excluded.unbilled_due`,
  [cutoff,month_start,next_payment,money(statement),money(unbilled),later_payment]);
 const [{spent}]=await query("select coalesce(sum(spending),0)::text spent from activity where category='education'");
 if(cents(spent)<cents(education)){
  await query("insert into forecast_items(on_date,title,amount,optional,reserve_key) values($1,'Education reserve',$2,false,$3)",
   [next_day,money(cents(spent)-cents(education)),`annual:${year}:education`]);
 }
}

if(import.meta.main){
 const [path,asOf,port='3390',dbPath='memory://']=process.argv.slice(2);
 if (!path || !asOf) throw new Error('Usage: node server/simulation.ts CONFIG AS_OF [PORT]');
 const config=JSON.parse(await readFile(path,'utf8')) as SimulationConfig;
 try {
  const localPreview=process.env.MONEYBOOK_LOCAL_PREVIEW==='1';
  const host=process.env.MONEYBOOK_SIM_HOST??'127.0.0.1';
  if(localPreview&&host!=='127.0.0.1')throw Error('Preview snapshot must bind to loopback');
  if(dbPath!=='memory://'&&!localPreview)throw Error('Writable simulation is available only in local preview');
  const app=await makeApp(dbPath,{asOf,localPreview,writable:localPreview&&dbPath!=='memory://',seed:db=>seedSimulation(db,config,asOf)});
  for(const signal of ['SIGINT','SIGTERM'])process.once(signal,()=>void app.close().then(()=>process.exit(0)));
  await app.listen({host,port:Number(port)});
 } catch(error) {
  console.error('Simulation startup failed:', (error as Error).message);
  process.exitCode=1;
 }
}
