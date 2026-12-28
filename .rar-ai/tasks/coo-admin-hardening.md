# COO Admin Hardening & Functional Recovery

Task: coo-admin-hardening | Owner: NABIAD COO | Implementer: ChatGPT
Base: c8261730f80833889cd9b3c9a11ca37c46a84fb2 (main); candidate reference: 7f6d00032d8254ed2797045f9584ad6c1f1644fb
Branch: ai/coo-admin-hardening-functional-recovery; review-only, 2026-12-28. Sole writer for this branch. Do not apply the SQL or merge/deploy without separate approval.

## Scope and review status
- Consolidates the existing 11-RPC candidate into one transactional proposal, adds five related Admin RPCs with the same server-side verified AAL2/active profile/live owned session/verified factor checks, and restricted execute grants.
- Explicitly guards the seven historical profile identifiers and the existing owner. Owner-role, activation and email changes or destructive owner operations are separate recovery procedures. Non-owner role changes/deactivation revoke sessions. Existing profile change audit trigger remains in place; direct audit writes and direct sales-access mutations are revoked.
- Repairs UI false success on zero-row profile writes; View As now refuses missing or malformed scope responses; other admin target wrappers check the historical-user guard.
- Replaces inherited email-based privileged signup defaults with inactive staff; admin-create explicitly activates the intended role. No signup policy switch or live data change has occurred.
- The legacy direct Auth-table write implementation was retained to preserve the current RPC contract; it is not a substitute for compatibility validation against the actual Supabase Auth version. Confirm supported Auth Admin API approach, identity/email-confirmation behavior, profile trigger and Auth constraints in a disposable instance before release. No assertion that these operations already work on production.
- The migration intentionally sits outside the historical applied-migration manifest. Never auto-run it or replay inherited migrations. Once validated and separately approved, record the checksum and the actual deployment evidence in the manifest. Do not publish this SQL to Cloudflare.
- The identity preflight checks the existing COO owner/Auth row, the seven inactive historical profiles and the pgcrypto dependency; these are defense-in-depth markers, not proof of Supabase project identity. Independently confirm project ref qllipgerovlypjokfvpx before any approved execution; do not use these identities in fixtures. In a disposable local fixture, substitute the anchors with synthetic UUIDs and an example.test address in a test-only SQL copy. Never use production Auth data or JWTs.

## Observed offline evidence
Node v24.24.0, isolated workspace; no production configuration or network-enabled app execution.
- `node --check src/app.js` PASS
- `node --check src/audit.js` PASS
- `node tests/unit/coo-admin-hardening-test.js` PASS 14 checks (mocked JS behavior and static SQL contract/dollar delimiter checks).
- PostgreSQL parse/execution, actual Auth user provisioning, catalog inspection, RLS multi-role tests, UI/PWA and live acceptance NOT RUN: disposable PostgreSQL/Supabase runtime not available. Static checks are not proof of database validity.
- Dedicated PR-only CI workflow runs the same offline checks (no deployment). CI results need independent observation after push. Cloudflare commit uses its deployment skip flag.

## Acceptance gates before merge or production execution
| Case | Expected in isolated disposable environment |
| --- | --- |
| Anonymous or staff/boss invokes each admin RPC | denied; no changes or audit forgery |
| Admin with AAL1, missing/expired/revoked/wrong-owner session, or no verified factor | denied |
| Admin AAL2 and valid owned session | legitimate operation succeeds atomically; appropriate audit event |
| Null, invalid, duplicate email, missing role, short or >72-byte password | rejected; no partial Auth or profile rows |
| Create staff/sales/boss/admin and authenticate | linked auth.users, identity and profile, least privilege; check actual Auth API compatibility |
| Direct signup with arbitrary email | inactive staff, not privileged |
| Edit/deactivate disposable account | correct profile, role, and revoked sessions as applicable; confirm UI affected row |
| Delete active/self/owner/historical user | denied; no accounting reference lost |
| Delete deactivated disposable account | inspect FK dependencies first; permitted only if safe, Auth/profile/audit transaction consistent |
| Email/password change, MFA reset, session revoke | authorized target only, correct credentials, session and verification invalidation; no secret logging |
| Profile direct update of protected owner or historical account | denied; protected account retained |
| Direct sales-group/audit writes or direct profile insert/delete | denied; RPC remains the allowed path |
| Sales access, module permissions, login policy | legitimate changes and audit; unauthorized direct access denied |
| View As RPC unavailable or invalid response | fails closed; never exposes unscoped preview |
| Concurrent group reassignment and account deletion/deactivation | no partial or stale authorization state |
| Audit actor and protected record integrity | inspect actor UID; no password/token; rollback on failures |
| Wrong database identity or missing dependencies | preflight aborts entire transaction |
| Unrelated finance UI, PWA desktop/mobile and staff access | regression suite and real browser acceptance required |
| Original NABIAD/Tally | never contacted, no original data used; COO posting/Bridge configuration unchanged |

## Rollout and recovery (not authorized by this PR)
First provision a separate disposable Supabase stack, confirm actual schema and function owners/grants, run full positive/negative tests and review direct Auth-table operations. Capture COO-only snapshot and exact current function definitions, triggers, grants and rollback sequence through approved read-only catalog access. Review dependencies and migration transaction; obtain separate owner authorization. Do not use a data restore to undo account actions. Roll back definitions/grants/trigger only with separately approved rollback SQL based on the real catalog. Deploy and perform authenticated real browser and PWA checks only after approval. No staff handover or Tally activation.

## Checkpoint
Offline implementation and tests recorded on this branch; PR and CI to be verified externally. Main, production, Bridge and Tally unchanged. Not a release or a database acceptance claim.

## Isolated execution follow-up (2026-12-28)
- Owner authorized PR #4 synthetic database validation, fixes and CI only. Base of follow-up: ebe20d8c6ea21d2e5290d27dea439490646a9f22. No production migration, merge, deployment or Tally.
- GitHub-hosted standard runner creates a new network-disabled PostgreSQL 16 container, no published ports or credentials from secrets. Test-only copy swaps all eight account anchors and email for fictional identities. Wrong-target negative test verifies transaction abort. Container/volume cleanup runs on exit. No production connection string is accepted.
- Fixtures reproduce the repository's relevant profile/audit/RLS tables, Auth columns and synthetic claims. They are minimal analogs, not the managed GoTrue schema, signed JWT validation, PostgREST, or full finance schema. Never promote the fixture or the sanitized SQL into production.
- Additional source review corrections: direct module-access JSON validation, session revocation when sales verification is reset, and all-session revocation on MFA reset (including current session). Runtime evidence must come from this PR's synthetic-postgres check; not yet observed at commit creation.
- Remaining release gates: compare actual isolated Supabase Auth schema and grants, test GoTrue provisioning/login/refresh/MFA with genuine issued test JWTs and PostgREST; full finance regressions and production approval. A passing fixture cannot establish production compatibility.
