# COO-BRIDGE-PR1 — stacked security/runtime candidate
- Owner: ChatGPT, authorized by COO owner on 2026-12-29.
- Dedicated branch: ai/coo-bridge-pr1-security-runtime; parent PR #1 branch coo/independent-tally-setup at d88ed3d8787cfbceef646ec9dca0f2db8069a2e6. Existing branch remains untouched.
- Schema reconstruction reference: main 7508a305a97ee4cd2bfbdc8e6aacd00057ab075a, exact SHA. This is NOT a main-target PR.
- Scope: bridge runtime boundary, empty-day retention, company/session RLS candidate, updater manifest, offline Windows runtime and synthetic tests. State: active 2026-12-29 UTC.
- Prior acceptance PR #13 exact-head 7cdf58afcec123dae5a4a96cc003cc0c6b0ac23d / run 52535650720 passed disposable sync and Windows compile; confirmed baseline cross-company and revoked-session JWT vulnerabilities, stale manifest. No need to rerun separate workstation acceptance.
- Local checks: 9 security/boundary unit tests passed, 27 existing synthetic fixture regression passed with explicit loopback-only test seam, manifest regenerated and checked. New hosted CI pending; remediation SQL is review-only, not release migration. Actual historical reconciliation data stays private/off-repository.
- Hard-coded activation and updater locks remain false. No real Tally API or COO production connection, credential save, task installation, posting, update, release, deployment or migration. Installer runs only on a disposable hosted Windows runner. No release binary distributed.
- Next: validate both hosted jobs and exact screenshots, private historical ID reconciliation, owner review of security SQL/catalog/rollback, explicit approval for any live operation. Historical identity comparison does not prove complete accounting reconciliation.
