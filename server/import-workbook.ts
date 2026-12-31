import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import pg from 'pg';

type Cell = string | number | boolean | null | undefined;
type Row = Cell[];
type Workbook = Record<string,Row[]>;
const text=(value:Cell)=>String(value??'').trim();
const date=(value:Cell)=>{
 if(typeof value==='number'&&Number.isInteger(value)) return new Date(Date.UTC(1899,11,30)+value*86400000).toISOString().slice(0,10);
 if(typeof value==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(value))return value;
 throw new Error('Missing or invalid workbook date');
};
const accountKind:Record<string,string>={'Bank':'bank','Cash':'cash','E-Wallet':'wallet','Credit Card':'credit','Investment':'investment','Arisan':'arisan'};
const typeMap:Record<string,string>={'Expense':'expense','Income':'income','Transfer':'transfer','Credit Card Payment':'card_payment','Refund':'refund','Reimbursement':'reimbursement','Investment Buy':'investment_buy','Investment Sell':'investment_sell','Dividend':'dividend','Interest':'interest','Fee':'fee','Tax':'tax','Arisan Contribution':'arisan_contribution','Arisan Payout':'arisan_payout'};
const absolute=(value:Cell)=>text(value).replace(/^-/,'');
const refHash=(value:object)=>createHash('sha256').update(JSON.stringify(value)).digest('hex');

export async function importWorkbook(client:{query:(sql:string,params?:any[])=>Promise<{rows:any[]}>},book:Workbook,opening:string,apply=false,asOf?:string,manageTransaction=true){
 const sources=['Accounts','Master Data','Transactions'];
 for(const source of sources) if(!book[source]) throw new Error('Missing tab '+source);
 const accounts=book.Accounts.filter(r=>accountKind[text(r[3])]&&r[1]&&r[2]);
 const master=book['Master Data'];
 if(manageTransaction)await client.query('begin');
 try{
  await client.query("select pg_advisory_xact_lock(hashtext('moneybook workbook import'))");
  for(const a of accounts) await client.query('insert into accounts(id,name,kind,archived,credit_limit) values($1,$2,$3,$4,$5) on conflict(id) do nothing',[a[1],a[2],accountKind[text(a[3])],a[7]===false,a[9]||null]);
  for(const c of master.filter(r=>typeof r[4]==='boolean'&&r[1]&&r[2])) await client.query('insert into categories(id,name,archived) values($1,$2,$3) on conflict(id) do nothing',[c[1],c[2],!c[4]]);
  for(const c of master.filter(r=>typeof r[13]==='boolean'&&r[8]&&r[9]&&r[10])) await client.query('insert into categories(id,name,parent,archived) values($1,$2,$3,$4) on conflict(id) do nothing',[c[8],c[10],c[9],!c[13]]);
  const accountIDs=new Map(accounts.flatMap(a=>[[text(a[1]),text(a[1])],[text(a[2]),text(a[1])],[`${a[2]} [${a[1]}]`,text(a[1])]]));
  const record=(p:object,ref:string)=>client.query('select record_transaction($1::jsonb,$2,$3)',[JSON.stringify(p),'import',ref]);
  for(const a of accounts){
   if(!a[5]||Number(a[5])===0)continue;
   const signed=Number(a[5])*(a[3]==='Credit Card'?-1:1);
   await record({date:date(opening),kind:'opening',amount:absolute(a[5]),...(signed<0?{side:'credit',from:a[1]}:{to:a[1]})},'opening:'+a[1]);
  }
  const planIds=new Set<string>();
  const unmappedPlans:string[]=[];
  for(const r of book.Events??[]){
   if(!r[1]||!r[2]||typeof r[7]!=='number')continue;
   const id=text(r[1]);
   if(!r[4]||!r[5]){unmappedPlans.push(id);continue;}
   const result=await client.query(`insert into plans(id,name,kind,starts,ends,budget,pause_daily)
    values($1,$2,'event',$3,$4,$5,$6) on conflict(id) do nothing returning id`,
    [id,r[2],date(r[4]),date(r[5]),r[7],r[8]===true]);
   if(!result.rows.length){
    const prior=await client.query(`select id from plans where id=$1 and name=$2 and kind='event'
     and starts=$3 and ends=$4 and budget=$5 and pause_daily=$6`,[id,r[2],date(r[4]),date(r[5]),r[7],r[8]===true]);
    if(!prior.rows.length) throw new Error('Event source differs from staging');
   }
   planIds.add(id);
  }
  const issues:number[]=[];
  const seen=new Map<string,number>();
  let posted=0;
  for(const [index,r] of book.Transactions.entries()){
   if(!r[1]||!(typeof r[1]==='number'||/^\d{4}-\d{2}-\d{2}$/.test(text(r[1])))) continue;
   const kind=typeMap[text(r[2])];
   const plan=text(r[25]||r[16]);
   if(r[21]!=='OK'||!kind||r[9]||r[11]||r[12]||(plan&&!planIds.has(plan))){
    issues.push(index+1);continue;
   }
   const payload={date:date(r[1]),kind,amount:text(r[5]||r[6]),from:accountIDs.get(text(r[13])),to:accountIDs.get(text(r[14])),category:text(r[23]||r[22])||undefined,note:text(r[8]),scope:text(r[19])||'Monthly',...(asOf?{pool:text(r[24])||undefined,budget_category:text(r[26])||undefined}:{}),plan:plan||undefined};
   const signature=refHash(payload);
   const seq=(seen.get(signature)??0)+1;
   seen.set(signature,seq);
   await record(payload,text(r[15])||`fingerprint:${signature}:${seq}`);
   posted++;
  }
  const checks:{account:string,matches:boolean}[]=[];
  for(const a of accounts){
   if(typeof a[15]!=='number'&&typeof a[15]!=='string'||text(a[15])==='')continue;
   const expected=a[3]==='Credit Card'?'-'+absolute(a[15]):text(a[15]);
   const {rows}=await client.query(
    "select coalesce(sum(delta),0)=$2::numeric matches from postings where account=$1 and on_date<=coalesce($3::date,(now() at time zone 'Asia/Jakarta')::date)",
    [a[1],expected,asOf??null]);
   checks.push({account:text(a[1]),matches:rows[0]?.matches===true});
  }
  const {rows}=await client.query('select count(*)::int unbalanced from (select id from postings group by id having sum(delta)<>0) x');
  const ok=!issues.length&&checks.every(c=>c.matches)&&checks.length===accounts.length&&rows[0].unbalanced===0;
  if(manageTransaction)await client.query(apply&&ok?'commit':'rollback');
  return {accounts:accounts.length,posted,events:planIds.size,unmappedPlans,unmappedRows:issues,reconciliation:checks,unbalanced:rows[0].unbalanced,applied:apply&&ok};
 }catch(e){if(manageTransaction)await client.query('rollback');throw e}
}

if(import.meta.main){
 const [path,opening,flag]=process.argv.slice(2);
 if(!path||!opening||!process.env.DATABASE_URL)throw new Error('Provide a private workbook JSON, opening date and DATABASE_URL');
 const client=new pg.Client({connectionString:process.env.DATABASE_URL});
 await client.connect();
 try{console.log(await importWorkbook(client,JSON.parse(await readFile(path,'utf8')),opening,flag==='--apply-core'))}
 catch(e){console.error('Import rolled back:',(e as {code?:string}).code??'invalid source');process.exitCode=1}
 finally{await client.end()}
}
