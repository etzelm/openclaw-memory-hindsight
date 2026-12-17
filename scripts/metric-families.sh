#!/usr/bin/env bash
# Metric families for live-proof.sh G1. A SOURCE is the plugin's METRIC_FAMILIES (src/metrics.ts,
# or dist/metrics.js in a packed build) or, for a .md file, the family table in docs/metrics.md.
#
#   scripts/metric-families.sh SOURCE              print the family names, one per line
#   scripts/metric-families.sh SOURCE PROM         print each family PROM has no
#                                                  "# TYPE openclaw_hindsight_<name>" line for
#   scripts/metric-families.sh check DOCS PLUGIN PROM
#       G1: print "missing=a,b" for families in DOCS or PLUGIN that PROM lacks, "undeclared=c"
#       for families in PROM that neither lists, "undocumented=d" for families in PROM that
#       PLUGIN declares but DOCS does not. Exit 1 on missing or undeclared, 0 otherwise.
#
# Exit: 0 ok, 1 a family is missing (or PROM cannot be read), 2 a SOURCE lists no family or
# cannot be read.
set -u
case "${1:-}" in
  check) [ $# -eq 4 ] || { sed -n '2,14p' "$0"; exit 2; } ;;
  *) [ $# -ge 1 ] && [ $# -le 2 ] || { sed -n '2,14p' "$0"; exit 2; } ;;
esac
exec python3 - "$@" <<'PY'
import re, sys

def families(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError as e:
        print(f"cannot read {path}: {e.strerror}", file=sys.stderr)
        sys.exit(2)
    if path.endswith(".md"):
        names = re.findall(r"^\| `([a-z0-9_]+)` +\| (?:counter|histogram|gauge) ", text, re.M)
    else:
        block = re.search(r"\bMETRIC_FAMILIES\b\s*(?::[^=]*)?=\s*\[(.*?)\n\s*\];", text, re.S)
        names = re.findall(r'\bname:\s*"([a-z0-9_]+)"', block.group(1)) if block else []
    if not names:
        print(f"no metric families in {path}", file=sys.stderr)
        sys.exit(2)
    return names

def route(path):
    try:
        prom = open(path, encoding="utf-8").read()
    except OSError:
        prom = ""
    return set(re.findall(r"^# TYPE openclaw_hindsight_([a-z0-9_]+) ", prom, re.M))

args = sys.argv[1:]
if args[0] == "check":
    docs, plugin, have = families(args[1]), families(args[2]), route(args[3])
    missing = [n for n in dict.fromkeys(docs + plugin) if n not in have]
    undeclared = sorted(have - set(docs) - set(plugin))
    undocumented = sorted((have & set(plugin)) - set(docs))
    out = [f"{k}={','.join(v)}" for k, v in
           (("missing", missing), ("undeclared", undeclared), ("undocumented", undocumented)) if v]
    if out:
        print(" ".join(out))
    sys.exit(1 if missing or undeclared else 0)
names = families(args[0])
if len(args) == 1:
    print("\n".join(names))
    sys.exit(0)
have = route(args[1])
missing = [n for n in names if n not in have]
if missing:
    print("\n".join(missing))
sys.exit(1 if missing else 0)
PY
