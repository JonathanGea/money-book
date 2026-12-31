# Moneybook

Moneybook uses Svelte, Vite, Tailwind CSS and Fastify. PostgreSQL migrations define the ledger and reporting routines. The cloud preview loads synthetic records into PGlite. Its database and the private workbook staging database are separate.

## Preview workspace

```sh
npm ci
npm run build
MONEYBOOK_DEMO=1 npm start
```

Fastify serves the frontend and API on port 3000. The synthetic records persist in `.demo-db-jade/`. The app rejects demo paths outside its dedicated database naming convention. After the cloud machine sleeps, start the process again if required.

## Editable simulation

Use Node.js 24 and run these commands from the project root.

```sh
npm ci
npm run build
node simulation/preview.mjs simulation/preview.example.json
```

Open http://localhost:3400. This local simulation starts with fictional data and supports transaction entry, the in-app amount keypad and editing. The latest date opens the working ledger. Earlier dates show reference reports. The working ledger persists under `simulation/.simulation-db-working/`. The first start can take a moment while the database is seeded.

The simulation is intended for the local computer or a private preview portal. Use the production configuration below for an authenticated app.

## Dedicated production database

Use Node 24 and a dedicated PostgreSQL or private Supabase database. With the migration owner's `DATABASE_URL`, run `npm run migrate`. The runner applies numbered migrations once in a transaction. Apply `db/bootstrap/roles.sql` as the owner if the environment supports role provisioning. Assign the no-login group roles to dedicated authenticated database identities. Use the app identity's `DATABASE_URL` for serving traffic. Treat credentials, owner access token, backups and workbook archives as secrets.

Configure HTTPS, an independently generated `OWNER_ACCESS_TOKEN` of at least 32 characters, and `PORT` if the host supplies one. Run `npm run build` and `npm start`. The owner gate sets a Secure, HttpOnly, SameSite=Strict session cookie with a 12-hour lifetime. Sessions expire when the service restarts. One Fastify instance is sufficient for the current single-owner design.

The migrations revoke access to Moneybook relations and functions from standard public Data API roles. Check grants on the actual Supabase instance and do not expose the owner or app database identity in a browser bundle. Use a private direct PostgreSQL connection or the provider's session-mode connection for migrations. Hosted Supabase connectivity and default privileges still need confirmation in the dedicated target.

## Ledger and Dot operations

The controlled entry points post exact IDR decimal strings and write the revision audit in the same transaction. Account balances are derived from postings. Transfers and card repayments move balances. A credit card purchase posts an expense when incurred. A refund reduces expense. Investment purchases use cash paid including costs. Investment sales use cash received after costs and a separately supplied cost basis. Fees, tax, and units can be tracked alongside the trade. Investment dividends and interest can be linked to the relevant portfolio account.

```sql
select record_dot_transaction(
  '{"date":"2026-12-29","kind":"expense","from":"ACCOUNT-ID","category":"CATEGORY-ID","amount":"12500.25","note":"Example"}'::jsonb,
  'stable-source-reference'
);
select id, name, kind, balance from account_balances;
select sum(spending) spending, sum(earnings) income
from activity where on_date >= '2026-12-01' and on_date < '2027-01-01';
select id, revision, recorded_at, actor from journal_audit where journal_id = 1;
select id from postings group by id having count(*) < 2 or sum(delta) <> 0;
```

Use stable account and category IDs. Keep the same payload and reference on retries. A changed payload under an existing reference returns a conflict. For an explicit correction pass the transaction ID and its current revision as arguments three and four to `record_dot_transaction`. To list API transactions use `GET /api/transactions` with date, category, account, plan and description filters. Both the app and Dot write through the same ledger function.

## Staging the workbook

The connector export must be a JSON object keyed by original tab name with unformatted cell values, including header rows and original column positions. Place the archive under `private-data/` with file mode 0600. The application only serves `dist/`. Leave the workbook and the existing email workflow in use during reconciliation.

```sh
node server/workbook-staging.ts private-data/workbook.json --local
node server/verify-staging.ts
```

The local importer writes to a dedicated private PGlite database. It stages source rows with workbook digests, normalizes balances, journals, holdings, calendar rules, annual caps, dated events, forecasts and settings, and verifies calculated totals before committing. A stable source reference takes precedence over the payload fingerprint. Fingerprints include an occurrence index, so identical legitimate transactions remain separate. A corrected row without a stable source reference needs explicit matching against its prior entry. Changed historical source rows and unsupported transaction types require reconciliation before using a new import to replace prior records.

For an empty dedicated staging PostgreSQL instance, use the migration owner's connection in `STAGING_DATABASE_URL` and run the same command with `--postgres-staging`. The local-only verification script is not a hosted smoke test. After provisioning, verify real imports, least-privilege connections, and recovery in the target before granting the app access.

The dated source forecast is carried over for the workbook's published horizon at its original as-of date. Later forecasts derive from the ledger, recurring salary and obligations, dated event costs, remaining annual caps, projected card payments and optional income. New actuals invalidate the source baseline. Compare plan and actual with the same as-of date. Missing dates, such as a payout date absent from source, remain unverified.

## Backup and recovery

Take encrypted private PostgreSQL backups before applying a real import. Use the owner connection for `pg_dump --format=custom` and retain the backup with the matching migration version. Restore into an isolated database first. Verify account balances, source references, transaction counts and the balance of every posting before changing the live connection. Never seed demo fixtures into the restored real database.

## Checks

```sh
npm run check
npm run build
npm test
python3 tests/browser.py
```

The browser checks require Playwright and Chromium. Use `MONEYBOOK_TEST_URL` to point them at a dedicated demo. The checks write synthetic transactions and generate screenshots.

### Receipt split and portfolio accounting

The receipt editor accepts JPEG and PNG up to 5 MB. Moneybook runs Tesseract on its own server through stdin and returns text for review. It needs an installed `tesseract` binary and the English trained language data. A photo or an OCR result is not needed for manual entry. No third-party OCR service is called. Scanned text and the original photograph are excluded from the ledger. The reviewed receipt, item allocations and named obligations are saved.

Equal and item/custom splits use exact decimal amounts and deterministic largest remainders. Item and custom splits allocate the final total proportionally to pre-charge shares. A split creates a single gross journal and one receivable per person. A correction before collections adds a linked reversal and replacement in the same database transaction. Record partial and final collections under Receivables. Where a receipt already has a collection or write-off, its existing journal and payment history stay in the ledger and require separate reconciliation.

The portfolio uses specific disposed cost basis entered with a sale. Net proceeds are the amount actually received after fees and tax. Deposits and withdrawals are movements of principal. Optional broker cash remains in the cash balance and is shown separately from investment holdings. Dated market values, position quantities and freshness follow recorded observations.
