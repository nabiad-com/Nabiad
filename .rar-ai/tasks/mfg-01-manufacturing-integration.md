# MFG-01 — Manufacturing integration (approved design)
Owner: ChatGPT via GitHub Connector; coordination issue #5.
Base: c8261730f80833889cd9b3c9a11ca37c46a84fb2.
Branch: ai/mfg-01-manufacturing-integration. Parallel PR #4 and #1 excluded.
Status: implementation and disposable acceptance in progress; **not release-approved**.

- Native COO shell/More navigation, 12 manufacturing routes, existing layout and theme.
- Isolated coo_mfg schema and RPCs; actual Supabase JWT session ownership, MFA,
  active profiles, explicit staff grant, boss read-only, no client table privileges.
- One physical factory supports many production lines; distinct versioned BOMs.
- Row validation, serialized optimistic revisions, stock and cumulative waste checks,
  immutable referenced BOM/completed orders and rate snapshots, actor audit. PostgreSQL numeric computes exact cost summaries (2-decimal BDT), including waste within issue value.
- Production feature flag defaults off. SQL proposal intentionally outside auto
  migrations. No environment connection, migration, deployment, Tally activation or
  production/offline write path. All tests only on disposable loopback infrastructure.
- CI uses real disposable Supabase and Chromium. Synthetic profile fixture matches
  the existing COO profile contract; browser uses actual native shell and module
  with a test-only boot adapter (no unrelated finance-table queries).
- This is MFG-01, not contract manufacturing, procurement/receipts, QA, Tally or
  accounting posting. Costing is based on recorded issue/labor/overhead and good output.
- Release gate: complete CI evidence, security review, actual COO schema compatibility
  inspection, PR #4 reconciliation, final owner approval; migration and feature flag
  activation require separate explicit authorization. Never touch original NABIAD/Tally.

## Production release preparation
Owner approved manufacturing activation. The release build enables the module only on Cloudflare main with the COO configuration; non-production builds remain disabled and `COO_MANUFACTURING_ENABLED=false` is the explicit kill switch. Apply the approved SQL before the release merges. This note is not evidence of production deployment.
