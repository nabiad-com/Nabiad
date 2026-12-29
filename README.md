<div align="center">

<img src="assets/icons/icon.svg" width="72" alt="NABIAD COO logo">

# NABIAD COO — Smart Finance Suite

**চেক রেজিস্টার · ব্যাংক ক্লোজিং · ক্যাশ বুক · কালেকশন · ইনভেন্টরি · ম্যানেজমেন্ট রিপোর্ট**

[![Live](https://img.shields.io/badge/Live-coo.nabiad.com-4f46e5?style=for-the-badge)](https://coo.nabiad.com)
![Source baseline](https://img.shields.io/badge/Source-6.252--coo.1-0ea5e9?style=for-the-badge)
![Hosting](https://img.shields.io/badge/Hosting-Cloudflare_Pages-f38020?style=for-the-badge)
![Backend](https://img.shields.io/badge/Backend-Independent_Supabase-3ecf8e?style=for-the-badge)

Independent finance workspace for the COO team. Bangla / English · Desktop / Mobile · PWA.

<img src="docs/screenshots/hero.jpg" alt="Illustrative desktop and mobile finance dashboard" width="100%">

<sub>Illustrative screenshots inherited from the source snapshot; not current COO production evidence.</sub>

</div>

> **Handover status: restricted.** COO login and imported database are established. Admin workflow completion and independent Tally acceptance remain open. Automated posting is disabled. Do not treat this README as release approval.


> Admin recovery candidate: see [.rar-ai/tasks/coo-admin-hardening.md](.rar-ai/tasks/coo-admin-hardening.md). The guarded RPC migration and offline regression checks are under review; runtime database acceptance and separate migration approval remain mandatory.

## 1. Environment and isolation

| Component | COO environment |
| --- | --- |
| Application | [coo.nabiad.com](https://coo.nabiad.com) |
| Source repository | `nabiad-com/Nabiad` (private), `main` |
| Hosting | Cloudflare Pages, project `nabiad-coo` |
| Backend | Dedicated Supabase project `qllipgerovlypjokfvpx` |
| Authentication | COO-specific accounts; password and TOTP support |
| Source release | `6.252-coo.1`; Cloudflare adds a commit-specific cache revision |
| Tally | Dedicated workstation, credentials and separate company dataset required; not activated |

**Mandatory:** [COO isolation policy](docs/COO-ISOLATION.md) applies to all staff, maintainers and AI agents. No connection, fallback, deployment, synchronization, backup or posting to the original NABIAD environment. Historical imported records are a snapshot, not a live link.

## 2. Finance modules

| Module | Features in the imported application |
| --- | --- |
| Dashboard | KPIs, balances, cash flow, daily operations and management reports |
| Cheque | Posting, status, register, cheque books, missing leaves, statement verification and photo support |
| Bank | Daily closing, balance snapshots, reports and account finder |
| Cash | Cash Book, Checker, summary, ledger, register and reports |
| Collection | Entry, approvals, party records, reports and posting history |
| Inventory | Niramoy, Distribution, Raw Material Factory, orders and reports |
| Tally & BI | Historical vouchers, ledger reports, reconciliation and management analytics |
| Administration | Accounts, users, roles, module permissions, security, audit and backup interfaces |
| Platform | Settings, reminders, bilingual UI, light/dark theme, export and PWA support |

Feature presence in source does not establish live functional acceptance. Backup schedules, push notifications, offline recovery and Tally automation require separate COO validation.

## 3. Access and security

- Staff receive named COO accounts with least-privilege module permissions. Admin and management operations must preserve role and MFA enforcement.
- Imported historical user identifiers are retained for audit integrity; seven historical accounts are locked and must remain hidden from ordinary user management.
- Never share owner accounts, recovery codes, API secrets, database passwords or the original project's credentials.
- Never grant blanket permissions to resolve a feature error; review RLS, function guards and negative tests.
- Do not give staff access to shared infrastructure or a shared Authenticator account.

See [module access guide](docs/guides/module-access.md) for inherited feature concepts, subject to the COO isolation policy.

## 4. Deployment and development

Cloudflare Pages builds the COO source using `bash scripts/build-pages.sh` and publishes only `_site`. Source configuration is intentionally blank; demo login is disabled. The production build requires `COO_SUPABASE_PUBLISHABLE_KEY` containing the COO publishable key. The script pins the dedicated backend URL and creates commit-specific asset/cache revisions.

- Verify the Cloudflare project, branch, domain and COO backend before deployment.
- Never publish the repository root, migration scripts, internal docs, backup files, credentials or confidential exports.
- Do not configure the original project's GitHub Pages, DNS, workflows or backups.
- For local UI engineering, use an explicitly isolated authorized test environment; do not assume the old demo instructions work.
- Do not re-run inherited SQL migrations against the restored COO database indiscriminately. Review the actual schema, current grants, backup and rollback first.

## 5. Source layout

```text
index.html, config.js, sw.js, manifest.json   App shell and PWA
src/                                        HTML app logic, CSS and modules
assets/, vendor/                            Icons and bundled libraries
database/                                   SQL migrations and evidence
scripts/build-pages.sh                       Allowlisted Cloudflare build
scripts/                                     Validation and backup utilities
tools/tally-bridge/                          Windows Tally Bridge
tests/                                       Test fixtures and regression suites
docs/                                        Guides, isolation and migration records
.rar-ai/                                     Engineering checkpoints
AGENTS.md                                   Mandatory agent entry point
```

Inherited workflow definitions are archived under `docs/migration-disabled-workflows/`; do not assume their jobs are active or restore them unchanged.

## 6. Independent Tally and staff handover

The independent Bridge implementation is under review in [PR #1](https://github.com/nabiad-com/Nabiad/pull/1). It separates the workstation/installer identity and adds initial network target guards. A private source repository requires an authorized distribution method; do not reuse the original updater or installer.

Before activation, confirm an isolated Windows PC, local Tally endpoint, separately backed-up company dataset, COO-only bridge identity, exact company/ledger mappings, replay protection, read-only sync and authorized sandbox posting/correction/cancellation tests. No historical queue deletion or blind replay.

### Acceptance checkpoint — 7 December 2026

| Gate | Status |
| --- | --- |
| Independent repository, app login, database snapshot | Established |
| Isolation policy | Merged |
| Historical queue | 330 records inspected; 0 unresolved by verified/manual-completion criteria |
| Admin functional completeness | Pending secure migration execution and workflow tests |
| Independent Bridge | Code in PR #1; full regression/Windows/Tally acceptance pending |
| Full staff handover | Not approved |

Latest read-only COO verification: one active admin, seven locked users, zero registered bridge users, zero enabled automatic posting settings, zero enabled automatic ledger creation. These are scoped observations, not a guarantee of complete isolation.

## 7. Quality, backup and maintenance

- Review the exact diff and current source before any merge. Run relevant JS/Python tests, build checks, role denial tests and live acceptance. Do not equate a successful Pages build with finance or Tally acceptance.
- Existing version and release policy remains in force; documentation updates do not require a source version bump.
- Take separate encrypted COO backups, verify recovery and keep restricted backup destinations independent. Automated backup scheduling is not established by this README.
- Maintain a dated acceptance record with PASS / FAIL / NOT RUN, exact target, evidence, rollback and owner sign-off.

## 8. Maintainer references

- [Mandatory isolation and acceptance gates](docs/COO-ISOLATION.md)
- [Historical source import](docs/COO-MIGRATION.md)
- [Agent rules](AGENTS.md)
- [Engineering checkpoint](.rar-ai/PROJECT_STATE.md)
- [Design and button standards](docs/design/UI_BUTTONS.md)
- [Design tokens](docs/design/UI_TOKENS.md)
- [Inherited change history](CHANGELOG.md)

---

<div align="center"><sub>NABIAD COO · Independent finance workspace · Authorized users only</sub></div>
