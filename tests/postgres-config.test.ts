import test from 'node:test';
import assert from 'node:assert/strict';
import {X509Certificate} from 'node:crypto';
import pg from 'pg';
import {postgresConfig} from '../server/postgres-config.ts';

test('Supabase connection uses the published CA and keeps TLS identity verification', ()=>{
 const url='postgresql://moneybook.test:sample@aws-1-ap-southeast-1.pooler.supabase.com:5432/postgres?sslmode=verify-full&application_name=Moneybook';
 const config=postgresConfig(url);
 const parsed=new URL(config.connectionString!);
 assert.equal(parsed.searchParams.get('sslmode'),null);
 assert.equal(parsed.searchParams.get('application_name'),'Moneybook');
 assert.equal(parsed.password,'sample');
 const client=new pg.Client(config);
 assert(client.ssl&&typeof client.ssl==='object');
 assert.equal(client.ssl.rejectUnauthorized,true);
 const certificates=client.ssl.ca;
 assert(Array.isArray(certificates));
 const provider=new X509Certificate(certificates.at(-1)!);
 assert.match(provider.subject,/CN=Supabase Root 2021 CA/);
 assert.equal(provider.fingerprint256,'80:70:25:AD:50:D4:ED:21:9D:2C:9C:7D:29:9C:00:4F:82:4E:B0:0C:F7:F6:5A:FE:F6:07:D0:7B:72:E6:CA:FA');
});

test('other providers and explicit Supabase TLS options are passed through', ()=>{
 for(const url of [
  'postgresql://localhost/postgres',
  'postgresql://db.example.com/postgres?sslmode=verify-full',
  'postgresql://aws-0-us-east-1.pooler.supabase.com/postgres?sslmode=verify-full&sslrootcert=%2Fcustom.pem',
  'postgresql://db.abcd.supabase.co/postgres?sslmode=disable'
 ]) assert.deepEqual(postgresConfig(url),{connectionString:url});
});
