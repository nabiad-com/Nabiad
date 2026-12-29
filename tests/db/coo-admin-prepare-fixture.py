#!/usr/bin/env python3
"""Create a test-only copy with fictional identity anchors; no DB/network access."""
from pathlib import Path
import re
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: coo-admin-prepare-fixture.py OUTPUT")
source = Path("database/coo_admin_rpc_hardening.sql").read_text()
uuid_re = re.compile(r"'([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})'")
zero = "00000000-0000-0000-0000-000000000000"
anchors = list(dict.fromkeys(v for v in uuid_re.findall(source) if v != zero))
if len(anchors) != 8 or source.count("'coo@nabiad.com'") != 1:
    raise SystemExit("unexpected anchor count; inspect the candidate")
for i, uid in enumerate(anchors, 1):
    source = source.replace(uid, f"10000000-0000-4000-8000-{i:012d}")
source = source.replace("'coo@nabiad.com'", "'owner@example.test'")
if any(uid in source for uid in anchors) or "coo@nabiad.com" in source:
    raise SystemExit("non-fixture identity remained")
Path(sys.argv[1]).write_text(source)
print("Prepared isolated migration copy (8 synthetic anchors)")
