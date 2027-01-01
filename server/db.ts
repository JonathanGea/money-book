import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import pg from 'pg';
import { basename, isAbsolute } from 'node:path';
import { migrate } from './migrations.ts';
import { postgresConfig } from './postgres-config.ts';
export async function openDatabase(demoPath?: string, seed?: (db: PGlite) => Promise<void>) {
 const persistentSimulation = !!seed && !!demoPath && isAbsolute(demoPath) && /^\.simulation-db-[a-z0-9-]+$/.test(basename(demoPath));
 if (seed && (process.env.DATABASE_URL || (demoPath !== 'memory://' && !persistentSimulation))) {
  throw new Error('Simulation requires isolated PGlite storage');
 }
 if (demoPath === undefined) {
  if (!process.env.DATABASE_URL) throw new Error('DATABASE_URL is required');
  const pool = new pg.Pool({...postgresConfig(process.env.DATABASE_URL),connectionTimeoutMillis:7000});
  return {query:(sql:string,args:unknown[]=[])=>pool.query(sql,args),close:()=>pool.end()};
 }
 if (!persistentSimulation && demoPath!=='memory://'&&!/^\.demo-db(?:-[a-z0-9-]+)?$/.test(demoPath)) {
  throw new Error('Demo databases must use a dedicated .demo-db path');
 }
 const db = new PGlite(demoPath);
 try {
  await migrate(db);
  if (seed) await seed(db);
  else await db.exec(await readFile(new URL('../db/demo.sql',import.meta.url),'utf8'));
 } catch (error) {
  await db.close();
  throw error;
 }
 return {query:(sql:string,args:unknown[]=[])=>db.query(sql,args),close:()=>db.close()};
}
