# Native COO operations candidate
- Base: COO main at f2b5df6d93a87580352b24294fb6def4713232bc.
- Scope: native Admin-only Receivable Aging, Costing filters; no SQL or backend writes, no deployment.
- Aging snapshot v1: object with version=1, company matches separately entered Accounts-approved independent company, currency=BDT, source=independent-coo-tally, basis=bill-wise-outstanding, complete=true, reference, asOf YYYY-MM-DD, reconciledNetCents signed safe integer, bills and credits arrays. Each row: id, partyId, partyName, date, outstandingCents positive integer (paisa). Credit rows are unallocated credits, not negative invoices. All dates at or before cutoff. Accounts verifies real source completeness and reconciliation independently; application validates structure and arithmetic, not authenticity. No estimate from mirror.
- Snapshot is local, memory-only; route exit clears it. No approval or posting mechanism.
- Costing reads existing authoritative snapshot totals, filters factory, line, status, dates and order search. No mixed quantity units.
- Run node tests/operations/aging.cjs; focused synthetic browser CI uses actual shell, temporary fixture adapter, no real authentication or database. Prior backend acceptance not repeated.
- This source-only candidate is not a production release; release approval remains separate.
