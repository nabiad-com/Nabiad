# COO-BRIDGE-PR1 — stacked security/runtime candidate
- Owner: ChatGPT, authorized by COO owner on 2026-12-29.
- Dedicated branch: ai/coo-bridge-pr1-security-runtime; parent PR #1 branch coo/independent-tally-setup at d88ed3d8787cfbceef646ec9dca0f2db8069a2e6. Existing branch remains untouched.
- Schema reconstruction reference: main 7508a305a97ee4cd2bfbdc8e6aacd00057ab075a, exact SHA. This is NOT a main-target PR.
- Scope: bridge runtime boundary, empty-day retention, company/session RLS candidate, updater manifest, offline Windows runtime and synthetic tests. State: active 2026-12-29 UTC.
- Prior acceptance PR #13 exact-head 7cdf58afcec123dae5a4a96cc003cc0c6b0ac23d / run 52535650720 passed disposable sync and Windows compile; confirmed baseline cross-company and revoked-session JWT vulnerabilities, stale manifest. No need to rerun separate workstation acceptance.
- Local checks: 9 security/boundary unit tests passed, 27 existing synthetic fixture regression passed with explicit loopback-only test seam, manifest regenerated and checked. New hosted CI pending; remediation SQL is review-only, not release migration. Actual historical reconciliation data stays private/off-repository.
- Hard-coded activation and updater locks remain false. No real Tally API or COO production connection, credential save, task installation, posting, update, release, deployment or migration. Installer runs only on a disposable hosted Windows runner. No release binary distributed.
- Next: validate both hosted jobs and exact screenshots, private historical ID reconciliation, owner review of security SQL/catalog/rollback, explicit approval for any live operation. Historical identity comparison does not prove complete accounting reconciliation.


## Hosted checkpoint and runtime correction (2026-12-29)
- Run 52538118754 at fd98ead05a033f61e3fbb0774075af214668f0e7: disposable SQL/JWT/ACL and real loopback sync PASS, manifest + 9/27 fixture tests PASS, actual installer build PASS, installed --engine FAILED native exit -1073740791 (0xC0000409).
- Run 52542279729 at d908edc01b8a03c2d24db8905ccfa31fa4617b93: same disposable-sync PASS, installed --engine same native failure. No screenshot or packaged runtime pass claimed.
- Corrective candidate: dispatch actual guarded engine/bridge routes before native Qt import, make owned console hidden with standard handles retained and UPX disabled, verify source GUI first and retain stdout/stderr on installed executable failure. Same fail-closed activation and no deployment. Rerun hosted acceptance required.
- Private historical snapshot comparator prepared separately, no company data or fingerprints in this branch; actual workstation comparison pending local execution.


## Root cause identified (2026-12-29)
- Run 52550897097, b6e44323c5542cfd00a78d007d14a8cc25793498: source Qt GUI screenshots PASS, binary build PASS, installed bootstrap FAILED. Actual stderr: shiboken signature_bootstrap.py line 3 ModuleNotFoundError for __future__, before app entry point (PyInstaller PySide6 runtime hook). This explains prior 0xC0000409 exits.
- Fix: explicitly collect missing standard-library dependency and supporting embedded-signature dependencies; assert archive coverage, then install and run exact binary. Also block low-level transport, credential storage/loading, scheduler removal and startup registry removal in the offline candidate, and no uninstall task modification. No live deployment or release.
- Follow-up run 52551644767 at c2d88016b62c867d021e012050a20c5832956a8d: new transport activation lock correctly refused the old direct synthetic-admin test call before Auth setup. Correct ONLY the independent loopback fixture HTTP client; it still rejects redirects/proxies and external URLs. The actual bridge transport continues to require the test-only activation seam. No weakening of candidate runtime or SQL.
- Windows job 162595258862 at c2d88016b62c867d021e012050a20c5832956a8d SUCCESS: actual installed binary, guarded engine/bridge exits, Qt offscreen screenshots, no task or credential files. Root cause corrected. Final combined CI pending only test-client adjustment.
- Visual inspection of actual installed artifact 18156363720 confirmed all four running screenshots were captured, but the Windows Qt offscreen backend rendered ASCII as missing glyphs. These images are not accepted as readable UI evidence. Switch to native Windows Qt platform, require valid font glyph coverage before screenshots and capture a wider 1600x1000 real window. Runtime lock/security behavior unchanged.
