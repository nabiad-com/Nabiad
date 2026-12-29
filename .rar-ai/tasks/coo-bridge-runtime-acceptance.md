# COO-BRIDGE — disposable sync and Windows build acceptance

- Owner/writer: ChatGPT dedicated acceptance task, authorized by COO owner 2026-12-29.
- Branch: `ai/coo-bridge-runtime-acceptance`. Base: `7508a305a97ee4cd2bfbdc8e6aacd00057ab075a`.
- Candidate: owner PR #1, `d88ed3d8787cfbceef646ec9dca0f2db8069a2e6`, checked out separately, never modified. PR #12 is independent local read-only evidence and unchanged.
- Scope: new non-deploying workflow + synthetic test files only. State: active, 2026-12-29 UTC.
- Checkpoint: actual copied company 2026-12-01 API + local XML selected 38 voucher ID/content SHA match; historical 37 IDs subset plus one; exact PR1 mock test run 27/27 via test-only local endpoint adapter. Do not rerun workstation checks.
- Acceptance: local Supabase CLI stack; schema replay + re-keyed synthetic admin/mfg proposals; real Auth JWT, anonymous/unregistered denial, company-wide baseline gap, test-only company ACL prototype, actual bridge upsert/retry/soft-delete/restore/mass-missing and 16 concurrent same-key writes; revocation. Windows exact candidate PyInstaller + Inno build, module inclusion, hash evidence only. No release, artifact installer distribution, app execution, live sync, production migration, posting, schedule install, original repo or original Tally access.
- Known release blockers: original mirror RLS trusts bridge registration across all companies; prototype not approved migration; check stale updater manifest and private release channel; confirm independent historical reconciliation before bounded live sync. Actual CI results pending.
