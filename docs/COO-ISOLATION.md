# NABIAD COO — mandatory isolation and secure handover
**Owner requirement (2026-12-07):** COO must operate independently. Never interfere with the original NABIAD application, database, Tally or infrastructure.

## Mandatory environment boundary
- COO: `nabiad-com/Nabiad`, `coo.nabiad.com`, dedicated Supabase project `qllipgerovlypjokfvpx`. Original: `ruhulaminrevens/nabiad`, `app.nabiad.com`, original backend and Tally. Original environment is strictly out of scope for COO work.
- Before any operation, verify repository, branch, account, deployment target, database identity, bridge identity, workstation, company and Tally data path. Fail closed on unknown or mismatched targets. Never fall back to original infrastructure.
- Never share production credentials, sessions, bridge tokens, updater channels, Windows task/service names, configuration/log/backup paths, Tally data directories, DNS/deployment workflows or privileged accounts across environments.
- No cross-environment replication, live sync, automatic posting, migration or restore. The imported accounting data and photos are historical snapshots, not a live connection. Preserve historical UIDs and accounting references; keep old accounts locked and hidden from ordinary user management.
- All fixes belong in the COO repository and COO environment only. Never change original production to resolve COO issues. This policy grants no write, merge, deployment, posting or destructive-action permissions.
- Preserve features, use free solutions, and grant staff only named COO-specific least-privilege accounts with independent MFA. Do not hand over shared infrastructure, mailbox or Authenticator credentials.

## Read-only audit checkpoint (2026-12-07)
Earlier live COO checks reported zero bridge users, enabled automatic posting settings, foreign servers, replication subscriptions, external connection extensions (pg_cron, pg_net, dblink, postgres_fdw), original endpoint references in inspected functions/views, public tables without RLS, public buckets, app secrets and vault secrets. No Edge Functions. Eight auth records: seven locked historical accounts and one active admin/profile. 165 private cheque photos. Original-side inspected functions, views, foreign servers and scheduled jobs had no direct COO endpoint reference. These findings are scoped to the audit, not a guarantee of complete isolation.
Security Advisor returned no ERROR; warnings concerning anonymous/authenticated SECURITY DEFINER functions and leaked-password protection remain for review. Historical posting queues contain 215 Cash & Bank and 115 Distribution records; counts do not imply all are pending.

## Mandatory pending acceptance gates
| Gate | Status |
| --- | --- |
| Admin Functional Completeness | FIX REQUIRED |
| Independent Tally Bridge | PENDING |
| Full Staff Handover | NOT APPROVED |

1. Admin: review missing create/delete user, reset password, change email and session-revocation RPC permissions, internal authorization, MFA/session checks, audit, RLS and historical account protections. No blanket grants. Test authorized and denied paths with disposable COO users; protect the sole active admin. Verify all relevant UI workflows.
2. Bridge: review and integrate independent workstation setup against latest main. Enforce COO-only backend identity; refuse original endpoints; pin authorized isolated local Tally endpoint and distinct company/data directory; separate credentials, updater, scheduler/services and paths. Prevent replay of historic posting queues with reviewed eligibility/cutoff controls; keep automated posting/cancellation/correction disabled until acceptance. Test wrong-target rejection, read-only sync, and separately authorized sandbox voucher posting/cancellation/idempotency on the other PC. Verify original environment remains unchanged. Actual staff PC and Tally tests are pending.
3. Handover: complete repository/history secret review, security checks, least-privilege staff acceptance, independent backup/restore and recovery instructions, Tally acceptance and owner sign-off. Limited authorized COO application access may be allowed by owner while posting remains disabled; unrestricted handover is not approved.

## Stop conditions and evidence
Stop before writes, posting or deployment whenever isolation is uncertain. Record exact target, test result, scope and rollback. Never delete records or queues merely to pass a test. Do not mark gates complete without actual evidence and owner acceptance. Documentation is not runtime enforcement; verify deployed configuration and technical controls separately.
