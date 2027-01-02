import {test} from 'node:test';
import assert from 'node:assert/strict';
import {makeApp} from '../server/app.ts';
import {accountIcon,planIcon,categoryIcon} from '../src/icon-catalog.ts';

test('account, asset and plan icon persistence is separate from identities and balances',async()=>{
 const app=await makeApp('memory://');
 try{
  const overview=async()=>(await app.inject('/api/overview')).json();
  const put=async(path:string,payload:any,status=200)=>{
   const reply=await app.inject({url:'/api/'+path,method:'POST',payload});
   assert.equal(reply.statusCode,status,reply.body);
  };
  const before=await overview();
  const bank=before.accounts.find(a=>a.id==='bank');
  const holding=before.accounts.find(a=>a.id==='portfolio');
  await put('accounts',{...bank,icon_key:'cash'});
  const {icon_key:ignored,...oldClient}=bank;
  await put('accounts',oldClient);
  await put('accounts',{...bank,icon_key:'fund'},400);
  await put('accounts',{...holding,icon_key:'fund'});
  for(const type of ['event','annual']){
   const record=before.plans.find(a=>a.kind===type);
   const plan={id:record.id,name:record.name,kind:type,starts:record.start_day,ends:record.end_day,budget:record.budget,pause_daily:record.pause_daily};
   await put('plans',{...plan,icon_key:'airplane'});
   await put('plans',plan);
  }
  const after=await overview();
  assert.equal(after.accounts.find(a=>a.id==='bank').icon_key,'cash');
  assert.equal(after.accounts.find(a=>a.id==='bank').balance,bank.balance);
  assert.equal(after.accounts.find(a=>a.id==='portfolio').icon_key,'fund');
  assert.equal(after.accounts.find(a=>a.id==='portfolio').balance,holding.balance);
  assert.deepEqual(after.plans.map(p=>[p.id,p.budget,p.icon_key]),before.plans.map(p=>[p.id,p.budget,'airplane']));
  await put('accounts',{...oldClient,icon_key:null});
  assert.equal(accountIcon((await overview()).accounts.find(a=>a.id==='bank')),'bank');
  assert.equal(accountIcon({kind:'wallet',icon_key:'absent'}),'wallet');
  assert.equal(accountIcon({kind:'bank',icon_key:'stock'}),'bank');
  assert.equal(planIcon({kind:'event',icon_key:'absent'}),'calendar');
 }finally{await app.close()}
});

test('semantic category defaults respect custom icons and parent fallback',()=>{
 for(const [name,key] of Object.entries({'Family Support':'family',Fashion:'shirt',Party:'party',Beverages:'glass',Coffee:'coffee','Food & Beverage':'meal'})){
  assert.equal(categoryIcon({name}),key);
  assert.equal(categoryIcon({name,icon_key:'star'}),'star');
 }
 assert.equal(categoryIcon({name:'Other'},{name:'Fashion'}),'shirt');
 assert.equal(categoryIcon({name:'Other'}),'category');
});
