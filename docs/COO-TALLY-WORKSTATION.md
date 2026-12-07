# COO independent Tally workstation setup

Target: https://coo.nabiad.com / private repository nabiad-com/Nabiad / COO Supabase project qllipgerovlypjokfvpx. This is a separate installation, not a second worker for the original environment. No new paid service is required by the bridge itself.

## Current default: disconnected

The copied accounting database is a historical snapshot. Keep all database posting switches OFF, tally_bridge_users empty, and the existing production PC, Tally, ODBC and scheduler untouched. COO application login was subsequently demonstrated. Bridge registration and posting remain disabled until separate acceptance. The example is not an active config. No real password, secret API key, or production config should be copied.

## Prepare another Windows PC when approved

1. Use a dedicated Windows PC with a separately backed-up TallyPrime company dataset. Do not point to the original PC, original shared Tally data directory or original network endpoint. Confirm the actual company, Tally licence and available local HTTP/XML port. Do not expose Tally's port to the internet.
2. Obtain a fresh authorized copy of the COO private repo, extract to a separate local folder and open tools/tally-bridge. Install Python 3.10+ if needed. Copy config.example.json to config.json only on a fresh installation; never overwrite an existing configuration. The example uses the sandbox port 19000, an empty company list, and all three local posting switches OFF. Set the real local Tally URL (often http://127.0.0.1:9000) only after approval and backup.
3. Once COO API grants, RLS, RPC and Auth are validated, create a dedicated COO Auth bridge identity with a new password and least privilege. Review the Auth creation trigger so it does not give this identity an ordinary app profile. Register only this identity in public.tally_bridge_users on the COO database. Use the COO publishable key and bridge email/password in Connections; never use a secret/service-role key in the client. The bridge saves the password with Windows DPAPI. Do not copy bridge_secret.json, config.json, bridge_state.json or UI settings from the original PC.
4. Run setup.bat from this copy. In Settings turn off automatic updates; the repository is private and the existing updater has no private-repo authentication. Use approved private distribution instead. Verify the Supabase URL exactly matches the COO project above. Confirm Tally endpoint is local and the company names match the separate dataset. Detect companies and use Test reading first (no upload). Do not install the schedule or run full history load yet.
5. Reconcile company names, ledger IDs, voucher GUIDs, date ranges and totals against the imported snapshot. The mirror upserts by company/GUID and can mark missing vouchers deleted on a reread; do not sync a different dataset under an existing company name. Approve a bounded test sync only after reconciliation and an independent backup. Confirm that original Supabase is unchanged. Enable nightly sync only after successful acceptance, on this dedicated PC. This branch changes the task to NabiadCOOBridgeNightly and separates installer identity, installation directory and application lock. Do not install the original and COO builds on the same workstation.
6. Keep Distribution posting, Cash & Bank posting, cancellation/correction and party creation disabled until a separate posting acceptance. Current posting code contains exact company names (Nabiad Distribution Ltd. and Nabiad-Cash & Bank); arbitrary company names are not yet supported for those write paths. For another company naming convention, implement explicit validated company mappings and test all posting/cancel/correction/party paths first. Review migrated pending queues, old voucher reservations and bank/party mappings; never replay historical approvals blindly. Use one authorized posting worker per environment and only enable both database and local switches after approval.

## Acceptance checklist

- Target URL and local Tally company dataset confirmed; no connection to original production.
- Bridge identity has minimum required API and database permissions; unauthorized identity denied.
- Local read test, small mirror sync and accounting reconciliation pass; no unexpected soft deletions.
- Separate Tally backup and rollback procedure verified.
- Optional posting: sandbox create/read-back, duplicate prevention, edit/cancel/correction, bank and party mappings verified; old queues reviewed.
- Windows scheduler and restart tests pass on the new PC.

## Stop / rollback

Close the COO bridge and remove its own scheduler on the dedicated PC if installed. Leave database and local posting switches OFF; revoke the COO bridge registration if needed. Do not delete historical accounting rows or alter original production settings.

Branch changes add initial network destination checks at bridge.py HTTP request entry points and nightly_sync.py configuration/port checks. The exact coo_boundary.py blob 11dcc7abc58e406d1b98effd647e0b22689a442e passed 17 offline endpoint cases in Python on 2026-12-07. This is not full integration acceptance. Redirect/proxy behavior, updater manifest, full mock regression suite, Windows packaging, distinct Tally dataset identity, posting paths and replay controls still require validation. Do not install or activate this branch as a production build until those gates pass.

## 2026-12-07 boundary test follow-up

The latest boundary implementation now rejects redirects, disables environment proxies in the Bridge HTTP transport, rejects control characters and rejects port zero. Actual offline Python unittest run: 3 test methods PASS (database origin, local Tally URL, redirect/proxy guard). Exact Git blob hashes verified against the locally tested files: coo_boundary.py 86a1606c312b5f45be94344fcf9246b264d5ae10; test_coo_boundary.py 6c37c0c13314dacc33812533043ff4f1f18f8fba. No network or accounting writes were made during testing. Full existing Bridge regression suite, updater manifest consistency, Windows installer, independent dataset and live integration tests remain NOT RUN. Do not merge or distribute a production installer on this evidence alone. Automatic posting remains disabled.
