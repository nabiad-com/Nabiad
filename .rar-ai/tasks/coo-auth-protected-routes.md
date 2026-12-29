# COO-AUTH-02 — Auth and protected routes
Owner: NABIAD COO. Sole writer: ChatGPT. Issue #10. Dedicated branch ai/coo-auth-protected-routes; base main c8261730f80833889cd9b3c9a11ca37c46a84fb2. Test dependency PR #9 candidate 6777f17a299f43355a20127fb24f19af2ea1dc10. 2026-12-29.

No production changes, no original NABIAD or Tally. PR #9 remains separate and untouched.

## Read-only verified COO catalog
Supabase project qllipgerovlypjokfvpx NABIAD-COO, ACTIVE_HEALTHY, PostgreSQL 17.12. Required 75/75 columns; 75 public tables all RLS-enabled; verified MFA for the sole active admin; seven historical profiles locked. Identity preflight matches. Bridge users zero; automatic posting, Cash & Bank posting, pilot and party ledger create disabled. The live my_role() definition fingerprint matches the pinned disposable PR #9 reconstructed baseline (34155070051431657a8a1e4116613a0b). The new PR4 guard and manufacturing schema are not applied. No sensitive user records or keys exported.

Existing client boot, MFA gate, protected hash-route menu and RLS role checks are retained. Live my_role() allows privileged accounts without a factor, permits missing session_id, and only checks session existence (not owner, expiry, database AAL or account ban). The proposed migration strengthens this existing role predicate and PR4 admin guard, preserving Staff/Sales role model and existing sales API pre-request rules. User metadata never authorizes roles. No source or schema overlap with existing PR4/MFG change files. No new public tables.

## CI acceptance
Dedicated hosted runner checks out PR9 exact source and replays recorded historical schema only inside local disposable Supabase, with synthetic identities, no production credentials or connections. Admin/MFG proposals applied only in the disposable DB. Test wrong preflight, real MFA/roles, signed JWT expiry/ownership/ban/revoke, protected Finance RLS, sales/staff scope, actual Chromium deep-link login and desktop/mobile screenshots. Pending until CI confirms. Existing PR9 133 isolated API/browser checks and 492 legacy SQL assertions are not repeated wholesale.

## Release
Apply only after PR9's SQL and approved migration/backup; verify owner MFA and current schema fingerprint again. Capture exact prior my_role and coo_admin_verified definitions and grants for rollback, actual backup recovery evidence, and owner approval. Do not enable posting or Tally. Production authentication settings and security advisor findings are separate gates. Existing intentional offline PWA cache behavior remains unchanged; no claim to retroactively revoke offline copies. Storage and other SECURITY DEFINER RPCs require separate scope review.

## Integrated release candidate
The Auth change is reconciled into existing release PR #9 on `ai/coo-production-release`, retaining both original parent commits and with no file overlap. All production actions remain gated by separate authorization; exact integrated CI must pass. Tally remains disabled and out of scope.
