# COO Security Hardening and Universal CI — 2027-01-01

- Scope: COO only; repository nabiad-com/Nabiad, base f2b5df6d93a87580352b24294fb6def4713232bc, branch ai/coo-security-universal-ci.
- Owner authorization: prepare and test PR; no merge, production SQL, deployment, original environment access, posting, live sync, or ruleset write.
- Existing 5 BoM revisions and 2 amount differences remain HOLD; the 10 naming cases remain accounts-review-ready, not signed off. No financial evidence or real company records are in the branch.
- Security review: both Cashbook RPCs matched the observed COO catalogs after CRLF normalization; legacy direct profile authorization needs a central verified role check. Preserve signatures, data handling, cancel/restore, raw imported voucher and audit contract. Candidate SQL checks known baseline definitions, exact role guard and RLS/privileges; outside migration manifest. Every operation must remain independently approved.
- Candidate testing: actual hosted disposable GoTrue/Postgres/PostgREST, synthetic identities and vouchers only, Windows offline installer/runtime test; unique future CI check on all main PRs. No production secrets. No deploy lane.
- Evidence: see PR jobs and artifacts for exact merge candidate SHA, actual test outcome and runtime evidence. Pending until run succeeds. Existing release checks and ruleset are not modified.
- Next approval: independent code/CI review; active ruleset required check and reviewer policy change only with separate authorization; production SQL and deployment require separate approved checkpoints.
