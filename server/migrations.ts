import {readFile,readdir} from 'node:fs/promises';
import pg from 'pg';
import type {PGlite} from '@electric-sql/pglite';
import {postgresConfig} from './postgres-config.ts';

const folder = new URL('../db/migrations/',import.meta.url);
export async function migrate(client:pg.Client|PGlite){
 const apply = async (tx:{query:(sql:string,params?:any[])=>Promise<{rows:any[]}>,run:(sql:string)=>Promise<unknown>})=>{
  await tx.run('create table if not exists schema_migrations(version text primary key)');
  await tx.query("select pg_advisory_xact_lock(hashtext('moneybook schema migrations'))");
  for(const file of (await readdir(folder)).filter(name=>/^\d{3}\.sql$/.test(name)).sort()){
   const exists=await tx.query('select 1 from schema_migrations where version=$1',[file]);
   if(exists.rows.length) continue;
   await tx.run(await readFile(new URL(file,folder),'utf8'));
   await tx.query('insert into schema_migrations values($1)',[file]);
  }
 };
 if('transaction' in client){
  await client.transaction(tx=>apply({query:(s,p)=>tx.query(s,p),run:s=>tx.exec(s)}));
 }else{
  await client.query('begin');
  try{
   await apply({query:(s,p)=>client.query(s,p),run:s=>client.query(s)});
   await client.query('commit');
  }catch(error){await client.query('rollback');throw error}
 }
}
if(import.meta.main){
 if(!process.env.DATABASE_URL)throw new Error('DATABASE_URL is required');
 const client=new pg.Client(postgresConfig(process.env.DATABASE_URL));
 await client.connect();
 try{await migrate(client);console.log('Moneybook migrations applied')}
 finally{await client.end()}
}
