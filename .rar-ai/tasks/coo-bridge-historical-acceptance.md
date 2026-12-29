# COO-BRIDGE-HISTORY — initial backfill acceptance
- Owner: ChatGPT, authorized by COO owner 2026-12-29. Scope only additive test harness and disposable workflow; PR #1 and #14 source/owner branches unchanged.
- Branch: ai/coo-bridge-historical-acceptance; base exact PR #14 head 6c9b4611e52b08363882d91c004776028a688a10. Same pinned schema reconstruction as PR #14.
- Goal: exercise the candidate XML parser and actual disposable Auth/PostgREST with a synthetic four-digit-sized population, an immutable historical set, held exceptions, an insert-only batch protocol, readback and partial interruption/replay/concurrency.
- No real voucher payload, identifier, fingerprint, financial amount, credential, or export in Git, public CI, or artifacts. No production SQL, migration, updater, scheduler, posting, or live sync. The test harness is not a production sync command.
- No need to rebuild Windows package; runtime code unchanged. Existing installed Windows acceptance from PR #14 remains separate evidence.
- Expected: historical rows and timestamps unchanged; duplicate keys not overwritten; readback rejects divergent collision; new batches complete, reruns idempotent, pagination safe, cross-company/revoked session denied. CI pending.
- Private exception adjudication remains a distinct release gate. This run cannot certify real historical amounts or source records. No merge or release without owner final approval.
