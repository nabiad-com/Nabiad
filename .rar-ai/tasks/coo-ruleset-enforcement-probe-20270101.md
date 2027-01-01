# COO ruleset enforcement probe — 2027-01-01

- Task: temporary, non-release documentation-only test branch; base `f2b5df6d93a87580352b24294fb6def4713232bc`.
- Owner-authorized scope: test required status-check enforcement on a normal pull request targeting main. Do not merge this probe. No runtime source, schema, configuration, credentials, or financial records are changed.
- Expected result: `coo-release-required` is required by the active main ruleset but is not defined on this baseline (PR #21 is unmerged). A regular PR lacking the new check must be blocked; legacy skipped checks alone are insufficient.
- Keep all production systems unchanged. Cloudflare Pages skip directive is used on the commit. No deployment, migration or live synchronization is authorized. Real exceptions remain held.
- Observe GitHub check evidence and merge-block state without invoking any merge operation. Retain the PR as non-release evidence and close it after the observation.
