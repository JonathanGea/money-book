// Serve only behind the private Cloud preview portal. The working ledger is local.
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {dirname, resolve} from 'node:path';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {setTimeout as delay} from 'node:timers/promises';

const configPath=resolve(process.argv[2]);
const settings=JSON.parse(await readFile(configPath,'utf8'));
const targets=Object.entries(settings.snapshots).sort(([a],[b])=>a.localeCompare(b));
if(!targets.length || targets.some(([day,port])=>
 !/^\d{4}-\d{2}-\d{2}$/.test(day) || !Number.isInteger(port) || port<1024 || port>65535
) || new Set(targets.map(([,port])=>port)).size!==targets.length)throw Error('Invalid snapshot mapping');

const workingDay=targets.at(-1)[0];
const workingStore=resolve(dirname(configPath),'.simulation-db-working');
const children=[];
const origin=port=>'http://127.0.0.1:'+port;
const allowedCalculations=new Set(['/api/goals/plan/compare','/api/goals/plan/what-if']);
const port=Number(process.env.PORT||3400);
const trustedOrigins=new Set(['http://localhost:'+port,'http://127.0.0.1:'+port]);
if(settings.hostedOrigin)trustedOrigins.add(new URL(settings.hostedOrigin).origin);

async function start(day,port){
 const base=origin(port);
 const probe=()=>fetch(base+'/api/health',{signal:AbortSignal.timeout(2000)});
 const listener=await probe().catch(()=>null);
 if(listener){await listener.body?.cancel();throw Error('Snapshot port occupied')}
 const args=['server/simulation.ts',settings.config,day,String(port)];
 if(day===workingDay)args.push(workingStore);
 const child=spawn(process.execPath,args,{
  stdio:'ignore',env:{...process.env,MONEYBOOK_SIM_HOST:'127.0.0.1',MONEYBOOK_LOCAL_PREVIEW:'1'}
 });
 children.push(child);
 for(let i=0;i<240;i++){
  await delay(1000);
  if(child.exitCode!==null||child.signalCode!==null)throw Error('Snapshot startup failed');
  const response=await probe().catch(()=>null);
  if(!response)continue;
  const health=await response.json();
  if(!response.ok||!health.simulation||health.asOf!==day)throw Error('Unexpected snapshot listener');
  return;
 }
 throw Error('Snapshot timed out');
}

// Seed the working copy first so visitors can start entering transactions while archives load.
const ready=new Map();
const working=start(workingDay,targets.at(-1)[1]);
ready.set(workingDay,working);
for(const [day,port] of targets){
 if(day!==workingDay)ready.set(day,working.then(()=>start(day,port)));
}
for(const pending of ready.values())pending.catch(()=>{});

async function route(req,res){
 res.setHeader('Cache-Control','no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const path=req.url;
 if(!path?.startsWith('/')||path.startsWith('//')||path.includes('\\'))return res.writeHead(400).end();
 const parsed=new URL(path,'http://preview.invalid');
 if(parsed.origin!=='http://preview.invalid')return res.writeHead(400).end();
 if(parsed.pathname==='/login'||parsed.pathname.startsWith('/login/'))return res.writeHead(404).end();
 const day=req.headers['x-moneybook-as-of']||workingDay;
 const target=targets.find(([date])=>date===day);
 if(!target)return res.writeHead(400).end();
 const readonly=day!==workingDay;
 if(!['GET','HEAD','POST'].includes(req.method)||
    (req.method==='POST'&&(!parsed.pathname.startsWith('/api/')||
      req.headers['sec-fetch-site']==='cross-site'||
      (req.headers.origin&&!trustedOrigins.has(req.headers.origin))||
      (readonly&&!allowedCalculations.has(parsed.pathname))))){
  return res.writeHead(403,{'Content-Type':'application/json'}).end(JSON.stringify({error:'Request not allowed'}));
 }
 const contentType=req.headers['content-type'];
 const image=parsed.pathname==='/api/receipt-text'&&['image/png','image/jpeg'].includes(contentType);
 const limit=image?5*1024*1024:32768;
 const chunks=[];
 let size=0;
 for await(const chunk of req){
  size+=chunk.length;
  if(size>limit)return res.writeHead(413).end();
  chunks.push(chunk);
 }
 const body=chunks.length?Buffer.concat(chunks):undefined;
 if(body&&req.method!=='POST')return res.writeHead(400).end();
 await ready.get(day);
 const result=await fetch(origin(target[1])+parsed.pathname+parsed.search,{
  method:req.method,body,redirect:'manual',signal:AbortSignal.timeout(60000),
  headers:contentType?{'Content-Type':contentType}:{}
 });
 for(const name of ['content-type','content-disposition'])if(result.headers.has(name))res.setHeader(name,result.headers.get(name));
 if(result.ok&&parsed.pathname==='/api/overview'){
  res.setHeader('X-Moneybook-Dates',targets.map(([date])=>date).join(','));
  res.setHeader('X-Moneybook-Read-Only',String(readonly));
 }
 res.writeHead(result.status).end(Buffer.from(await result.arrayBuffer()));
}

const server=createServer((req,res)=>route(req,res).catch(()=>{
 res.writeHead(503,{'Content-Type':'application/json','Retry-After':'5'}).end('{"error":"Snapshot unavailable"}');
}));
for(const signal of ['SIGINT','SIGTERM'])process.once(signal,async()=>{
 server.close();
 await Promise.all(children.map(child=>{
  if(child.exitCode!==null||child.signalCode!==null)return;
  const closed=once(child,'exit');
  child.kill();
  return closed;
 }));
 process.exit(0);
});
server.listen(port,process.env.PORT?'0.0.0.0':'127.0.0.1');
await once(server,'listening');
