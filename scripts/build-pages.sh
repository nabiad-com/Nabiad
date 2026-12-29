#!/usr/bin/env bash
# Builds the GitHub Pages site into _site/ with only the files the live app serves (S2, decision D-REPO-01).
# Everything else in the repository (database/, docs/, tests/, tools/, scripts/, .rar-ai/, agent files) is left out.
# Used by .github/workflows/pages.yml; run it locally with: bash scripts/build-pages.sh && ls -R _site
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-_site}"
FILES=(index.html sw.js config.js manifest.json CNAME .nojekyll favicon.ico apple-touch-icon.png)
DIRS=(src assets vendor)
rm -rf "$OUT"; mkdir -p "$OUT"
for f in "${FILES[@]}"; do cp -p "$f" "$OUT/"; done
for d in "${DIRS[@]}"; do cp -pR "$d" "$OUT/"; done

# COO-only build-time public configuration. No secret keys in browser assets.
if [[ "${CF_PAGES:-}" == "1" && "${CF_PAGES_BRANCH:-}" == "main" && -z "${COO_SUPABASE_PUBLISHABLE_KEY:-}" ]]; then
  echo "COO configuration missing: set COO_SUPABASE_PUBLISHABLE_KEY in Production variables" >&2
  exit 1
fi
if [[ -n "${COO_SUPABASE_PUBLISHABLE_KEY:-}" ]]; then
  node - "$OUT/config.js" <<'NODE'
const fs = require('node:fs');
const vm = require('node:vm');
const file = process.argv[2];
const key = process.env.COO_SUPABASE_PUBLISHABLE_KEY;
if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(key)) throw new Error('COO publishable key required');
const context = { window: {} };
vm.runInNewContext(fs.readFileSync(file, 'utf8'), context);
const cfg = context.window.NABIAD_CONFIG;
if (!cfg || cfg.ALLOW_DEMO !== false || cfg.SUPABASE_URL || cfg.SUPABASE_ANON_KEY) throw new Error('Unexpected COO configuration baseline');
cfg.SUPABASE_URL = 'https://qllipgerovlypjokfvpx.supabase.co';
cfg.SUPABASE_ANON_KEY = key;
// Owner-approved COO production release; the explicit false value is a kill switch.
// All non-production builds remain off. SQL must be applied before merging this release.
const productionCoo = process.env.CF_PAGES === '1' && process.env.CF_PAGES_BRANCH === 'main';
cfg.MANUFACTURING_ENABLED = productionCoo && process.env.COO_MANUFACTURING_ENABLED !== 'false';
fs.writeFileSync(file, 'window.NABIAD_CONFIG = ' + JSON.stringify(cfg, null, 2) + ';\n');
NODE
  echo "COO Supabase public configuration generated"
fi


# Cloudflare deployments get a distinct asset/cache revision per source commit.
# Keep the source release version and offline-shell compatibility intact.
if [[ "${CF_PAGES:-}" == "1" ]]; then
  node - "$OUT" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const dir = process.argv[2];
const sha = process.env.CF_PAGES_COMMIT_SHA || '';
if (!/^[a-f0-9]{40}$/i.test(sha)) throw new Error('Missing Cloudflare commit SHA');
const htmlFile = path.join(dir, 'index.html');
const swFile = path.join(dir, 'sw.js');
const html = fs.readFileSync(htmlFile, 'utf8');
const sw = fs.readFileSync(swFile, 'utf8');
const version = sw.match(/^const VERSION = "([\w.-]+)";$/m)?.[1];
if (!version || !html.includes('src="src/app.js?v=' + version + '"')) throw new Error('Shell and worker versions do not match');
const revision = version + '-' + sha.slice(0, 12).toLowerCase();
const nextHtml = html.split('?v=' + version + '"').join('?v=' + revision + '"');
const nextSw = sw.replace('const VERSION = "' + version + '";', 'const VERSION = "' + revision + '";');
if (!nextHtml.includes('src="src/app.js?v=' + revision + '"') || !nextSw.includes('const VERSION = "' + revision + '";')) throw new Error('Cache revision generation failed');
fs.writeFileSync(htmlFile, nextHtml);
fs.writeFileSync(swFile, nextSw);
console.log('COO cache revision: ' + revision);
NODE
fi

fail=0
# 1. every script, stylesheet and icon index.html names must be in the site
for u in $(grep -oE '(src|href)="[^"#:]+"' index.html | sed -E 's/^(src|href)="//; s/"$//; s/\?.*$//' | sort -u); do
  [ -e "$OUT/$u" ] || { echo "missing (index.html): $u"; fail=1; }
done
# 2. every file the service worker caches on install must be in the site
for u in $(sed -n '/^const CORE = \[/,/^\];/p' sw.js | grep -oE '"[^"]+\.(js|css|json|svg|png)"' | tr -d '"'); do
  [ -e "$OUT/$u" ] || { echo "missing (sw.js CORE): $u"; fail=1; }
done
# 3. every vendor script and data file the app loads on demand must be in the site
for u in $(grep -ohE '"(vendor/[^"]+)"' src/*.js | tr -d '"' | sort -u); do
  [ -e "$OUT/$u" ] || { echo "missing (src loadScript/fetch): $u"; fail=1; }
done
# 4. manifest icons
for u in $(grep -oE '"src": *"[^"]+"' manifest.json | sed -E 's/.*"src": *"//; s/"$//' | sort -u); do
  [ -e "$OUT/$u" ] || { echo "missing (manifest.json): $u"; fail=1; }
done
# 5. nothing from outside the allowlist
for x in database docs tests tools scripts .rar-ai .github .agents .claude AGENTS.md CLAUDE.md GEMINI.md README.md CHANGELOG.md; do
  [ ! -e "$OUT/$x" ] || { echo "must not be published: $x"; fail=1; }
done
[ "$fail" = 0 ] || { echo "Pages build check FAILED"; exit 1; }
echo "Pages site OK: $(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1)"
