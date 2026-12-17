#!/usr/bin/env bash
# Offline test of scripts/metric-families.sh, the family list live-proof.sh G1 checks.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/metric-families.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0
fail=0

ok() { pass=$((pass + 1)); echo "ok - $1"; }
not_ok() { fail=$((fail + 1)); echo "not ok - $1"; }
check() { if eval "$2"; then ok "$1"; else not_ok "$1"; fi; }

# The source list and the docs table must name the same families, so the list G1 uses is the
# documented one.
bash "$SCRIPT" "$HERE/../src/metrics.ts" > "$WORK/src.txt"; src_rc=$?
check "reads METRIC_FAMILIES from src/metrics.ts" '[ "$src_rc" = 0 ] && [ -s "$WORK/src.txt" ]'
grep -E '^\| `[a-z0-9_]+` +\| (counter|histogram|gauge) ' "$HERE/../docs/metrics.md" \
  | sed -E 's/^\| `([a-z0-9_]+)`.*/\1/' > "$WORK/docs.txt"
check "docs/metrics.md table lists the same families as src/metrics.ts" \
  'diff <(sort "$WORK/src.txt") <(sort "$WORK/docs.txt") >/dev/null && [ -s "$WORK/docs.txt" ]'

# The packed build is tsc output: same names, JS layout, no type annotation.
cat > "$WORK/metrics.js" <<'EOF'
export const METRICS_ROUTE_PATH = "/plugins/hindsight-native/metrics";
export const METRIC_FAMILIES = [
    {
        name: "recall_total",
        type: "counter",
    },
    {
        name: "retain_queue_depth",
        type: "gauge",
    },
];
const FOLDED_HELP = METRIC_FAMILIES.find((f) => f.name === "not_a_family").help;
EOF
check "reads the compiled dist/metrics.js layout" \
  '[ "$(bash "$SCRIPT" "$WORK/metrics.js" | tr "\n" " ")" = "recall_total retain_queue_depth " ]'

prom() { for n in "$@"; do printf '# HELP openclaw_hindsight_%s x\n# TYPE openclaw_hindsight_%s counter\n' "$n" "$n"; done; }
prom recall_total retain_queue_depth > "$WORK/all.prom"
out=$(bash "$SCRIPT" "$WORK/metrics.js" "$WORK/all.prom"); rc=$?
check "every declared family present: exit 0, no output" '[ "$rc" = 0 ] && [ -z "$out" ]'

prom recall_total retain_queue_depth recall_new_family_total > "$WORK/extra.prom"
out=$(bash "$SCRIPT" "$WORK/metrics.js" "$WORK/extra.prom"); rc=$?
check "an extra family from a later release is not a failure" '[ "$rc" = 0 ] && [ -z "$out" ]'

prom recall_total > "$WORK/short.prom"
out=$(bash "$SCRIPT" "$WORK/metrics.js" "$WORK/short.prom"); rc=$?
check "a missing family: exit 1, named" '[ "$rc" = 1 ] && [ "$out" = retain_queue_depth ]'

prom recall_total | sed 's/openclaw_hindsight_/openclaw_plugin_hindsight_native_/' > "$WORK/other.prom"
out=$(bash "$SCRIPT" "$WORK/metrics.js" "$WORK/other.prom"); rc=$?
check "another prefix does not count" '[ "$rc" = 1 ] && [ "$(echo "$out" | wc -l | tr -d " ")" = 2 ]'

out=$(bash "$SCRIPT" "$WORK/metrics.js" "$WORK/absent.prom"); rc=$?
check "an unreadable scrape: exit 1, every family missing" '[ "$rc" = 1 ] && [ "$(echo "$out" | wc -l | tr -d " ")" = 2 ]'

# check mode (G1): the route against the docs table and the plugin's list.
cat > "$WORK/metrics.md" <<'EOF'
| Series (after the prefix) | Type    | Labels |
| ------------------------- | ------- | ------ |
| `recall_total`            | counter | `bank` |
| `retain_queue_depth`      | gauge   | `bank` |
EOF
check "reads the docs/metrics.md table layout" \
  '[ "$(bash "$SCRIPT" "$WORK/metrics.md" | tr "\n" " ")" = "recall_total retain_queue_depth " ]'
out=$(bash "$SCRIPT" check "$WORK/metrics.md" "$WORK/metrics.js" "$WORK/all.prom"); rc=$?
check "check: all present -> exit 0, no output" '[ "$rc" = 0 ] && [ -z "$out" ]'
out=$(bash "$SCRIPT" check "$WORK/metrics.md" "$WORK/metrics.js" "$WORK/short.prom"); rc=$?
check "check: documented family missing from the route -> exit 1" \
  '[ "$rc" = 1 ] && [ "$out" = "missing=retain_queue_depth" ]'
# A build that drops retain_queue_depth from its list and from its route.
printf 'export const METRIC_FAMILIES = [\n    { name: "recall_total" },\n];\n' > "$WORK/dropped.js"
check "dropped build declares one family" '[ "$(bash "$SCRIPT" "$WORK/dropped.js")" = recall_total ]'
out=$(bash "$SCRIPT" check "$WORK/metrics.md" "$WORK/dropped.js" "$WORK/short.prom"); rc=$?
check "check: dropped from plugin list and route but documented -> exit 1" \
  '[ "$rc" = 1 ] && [ "$out" = "missing=retain_queue_depth" ]'
out=$(bash "$SCRIPT" check "$WORK/metrics.md" "$WORK/metrics.js" "$WORK/extra.prom"); rc=$?
check "check: route family neither lists -> exit 1, undeclared" \
  '[ "$rc" = 1 ] && [ "$out" = "undeclared=recall_new_family_total" ]'
printf 'export const METRIC_FAMILIES = [\n    { name: "recall_total" },\n    { name: "retain_queue_depth" },\n    { name: "recall_new_family_total" },\n];\n' > "$WORK/newer.js"
out=$(bash "$SCRIPT" check "$WORK/metrics.md" "$WORK/newer.js" "$WORK/extra.prom"); rc=$?
check "check: declared but undocumented -> exit 0, reported" \
  '[ "$rc" = 0 ] && [ "$out" = "undocumented=recall_new_family_total" ]'
bash "$SCRIPT" check "$WORK/nope.md" "$WORK/metrics.js" "$WORK/all.prom" >/dev/null 2>&1; rc=$?
check "check: unreadable docs -> exit 2" '[ "$rc" = 2 ]'

# live-proof.sh G1 names the family source it used.
check "live-proof G1 shows source=dist or source=src" \
  'grep -q "flabel=dist" "$HERE/live-proof.sh" && grep -q "flabel=src" "$HERE/live-proof.sh" && grep -q "source=\$flabel" "$HERE/live-proof.sh"'

echo 'export const OTHER = [];' > "$WORK/none.js"
bash "$SCRIPT" "$WORK/none.js" >/dev/null 2>&1; rc=$?
check "a source without METRIC_FAMILIES: exit 2" '[ "$rc" = 2 ]'
bash "$SCRIPT" "$WORK/nope.js" >/dev/null 2>&1; rc=$?
check "an unreadable source: exit 2" '[ "$rc" = 2 ]'
bash "$SCRIPT" >/dev/null 2>&1; rc=$?
check "no arguments: exit 2" '[ "$rc" = 2 ]'

echo "PASS $pass FAIL $fail"
[ "$fail" -eq 0 ]
