# Current COO migration note — 2026-12-07

The historical import note below describes the initial source snapshot, not today's live state. COO hosting, dedicated database snapshot and sign-in have since been established. Demo access is disabled. See README.md and COO-ISOLATION.md for the authoritative current status. Full staff handover and independent Tally acceptance are still pending; no original environment fallback.

## Historical import record

# COO independent snapshot

Source: ruhulaminrevens/nabiad, commit 43c3d4c65c93831b2c7dfa56c6d954e2f0dddec4.
Destination: nabiad-com/Nabiad. Intended domain: coo.nabiad.com.

Imported source only, without original Git history, credentials, or encrypted historical dataset (history.enc).
Original workflow definitions are archived in docs/migration-disabled-workflows; do not enable production backup/deploy jobs.
Supabase URL and key are empty for demo mode. Configure a dedicated test/COO backend before using real data.
Tally example uses sandbox port/company. Never run the bridge against production Tally without separate explicit authorization.
Private repo updater requires separate supported authorization or private release distribution.
Deploy only the allowlisted _site output of scripts/build-pages.sh, not the repository root.
DNS, hosting, separate database creation, full secret review, and functional acceptance are not part of this import.
Existing documentation/screenshots are copied from the public source and may describe the old environment; review before sharing or deployment.
