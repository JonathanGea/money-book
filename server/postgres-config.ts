import {readFileSync} from 'node:fs';
import {getCACertificates} from 'node:tls';
import type {ClientConfig} from 'pg';

const supabaseHost=/^(?:db\.[a-z0-9]+\.supabase\.co|aws-[0-9]+-[a-z0-9-]+\.pooler\.supabase\.com)$/;

// Supabase publishes this CA for its managed PostgreSQL endpoints.
// Source: https://supabase-downloads.s3.amazonaws.com/prod/ssl/prod-ca-2021.crt
export function postgresConfig(connectionString:string):ClientConfig {
 const url=new URL(connectionString);
 const sslOptions=['ssl','sslcert','sslkey','sslrootcert','sslcrl','uselibpqcompat'];
 const useSupabaseCa=supabaseHost.test(url.hostname) &&
  url.searchParams.get('sslmode')==='verify-full' &&
  !sslOptions.some(name=>url.searchParams.has(name));

 if(!useSupabaseCa)return {connectionString};
 // pg gives SSL URL parameters precedence over the explicit TLS options.
 // Keep full certificate and hostname verification with the provider CA.
 url.searchParams.delete('sslmode');
 return {
  connectionString:url.toString(),
  ssl:{
   rejectUnauthorized:true,
   ca:[...getCACertificates('default'),readFileSync(new URL('./certs/supabase-root-2021.pem',import.meta.url),'utf8')]
  }
 };
}
