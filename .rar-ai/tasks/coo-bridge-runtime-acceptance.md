# COO-BRIDGE — disposable sync and Windows build acceptance

- Owner/writer: ChatGPT dedicated acceptance task, authorized by COO owner 2026-12-29.
- Branch: `ai/coo-bridge-runtime-acceptance`. Base: `7508a305a97ee4cd2bfbdc8e6aacd00057ab075a`.
- Candidate: owner PR #1, `d88ed3d8787cfbceef646ec9dca0f2db8069a2e6`, checked out separately, never modified. PR #12 is independent local read-only evidence and unchanged.
- Scope: new non-deploying workflow + synthetic test files only. State: active, 2026-12-29 UTC.
- Checkpoint: actual copied company 2026-12-01 API + local XML selected 38 voucher ID/content SHA match; historical 37 IDs subset plus one; exact PR1 mock test run 27/27 via test-only local endpoint adapter. Do not rerun workstation checks.
- Acceptance: local Supabase CLI stack; schema replay + re-keyed synthetic admin/mfg proposals; real Auth JWT, anonymous/unregistered denial, company-wide baseline gap, test-only company ACL prototype, actual bridge upsert/retry/soft-delete/restore/mass-missing and 16 concurrent same-key writes; revocation. Windows exact candidate PyInstaller + Inno build, module inclusion, hash evidence only. No release, artifact installer distribution, app execution, live sync, production migration, posting, schedule install, original repo or original Tally access.
- Known release blockers: original mirror RLS trusts bridge registration across all companies; prototype not approved migration; check stale updater manifest and private release channel; confirm independent historical reconciliation before bounded live sync. Actual CI results pending.

## First hosted run 52534594958 (exact acceptance head 8c32dde657e148fc72950e20d23603e70a6f0438)
- Disposable sync job SUCCESS (actual GoTrue/PostgREST/DB): anonymous/unregistered/invalid JWT/self-registration denied; app account hidden; baseline cross-company write HTTP 201 confirmed; disposable company scope blocks it; exact runtime uploaded three vouchers, three ledgers, four groups and one stock month, repeat/idempotency, controlled soft-delete restoration, mass missing guard, 16 concurrent same-key requests yield one row, hard-delete ineffective, five successful audit runs and registration revocation. Evidence artifact 18150471601.
- Windows build job FAILED before compiler: Python default CP1252 could not decode UTF-8 Bangla UI source (UnicodeDecodeError). Fix acceptance script only: explicit UTF-8 and Git blob hashing. Add incorrect-password, cross-company select/update and all mirror-table negative tests. Rerun pending; no installer distributed.
