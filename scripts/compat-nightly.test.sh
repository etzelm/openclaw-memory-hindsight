#!/usr/bin/env bash
# Tests for scripts/compat-nightly.sh against a throwaway git repo whose compat-matrix.sh is a
# stub: latest-release tag choice, the status textfile, the exit when WORK_ROOT cannot be
# written, leftover run recovery and the installed-script drift gauge. No network, no OpenClaw,
# no Hindsight. Run: bash scripts/compat-nightly.test.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
NIGHTLY=$HERE/compat-nightly.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/hs-nightly-test.XXXXXX")
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$3] got [$2]"; fails=$((fails + 1)); fi; }
metric() { sed -n "s/^$1 \\(.*\\)\$/\\1/p" "$2" 2>/dev/null; }

# A package repo with tags v0.9.0, v0.10.0 (highest by version, not by text) and v0.11.0-rc.1
# (not a release). The stub matrix records the package version it ran and exits STUB_EXIT.
R=$T/pkg
git init -q "$R"
git -C "$R" config user.email t@t; git -C "$R" config user.name t
mkdir -p "$R/scripts"
cat > "$R/scripts/compat-matrix.sh" <<'EOF'
#!/usr/bin/env bash
sed -n 's/^  "version": "\(.*\)",$/\1/p' "$2/package.json" > "$STUB_OUT"
[ -n "${STUB_UNEXPECTED:-}" ] && echo "Unexpected cells: $STUB_UNEXPECTED. Partial cells (turn checks SKIP): 0."
# STUB_RUN_DIR: a run whose results copy failed, as compat-matrix.sh reports it.
if [ -n "${STUB_RUN_DIR:-}" ]; then
  mkdir -p "$STUB_RUN_DIR" 2>/dev/null && echo red > "$STUB_RUN_DIR/MATRIX.md"
  echo "matrix: $STUB_RUN_DIR (copy to $4 failed; copy it and delete it)"
fi
exit "${STUB_EXIT:-0}"
EOF
chmod +x "$R/scripts/compat-matrix.sh"
for v in 0.9.0 0.10.0 0.11.0-rc.1; do
  printf '{\n  "version": "%s",\n  "name": "x"\n}\n' "$v" > "$R/package.json"
  git -C "$R" add -A; git -C "$R" commit -q -m "$v"; git -C "$R" tag "v$v"
done
printf '{\n  "version": "0.12.0-dev",\n  "name": "x"\n}\n' > "$R/package.json"
# Only develop has the API contract check; its stub records the URL and exits STUB_DRIFT.
cat > "$R/scripts/api-contract.mjs" <<'EOF'
import { writeFileSync } from "node:fs";
writeFileSync(process.env.STUB_DRIFT_OUT, process.argv.slice(2).join(" "));
process.exit(Number(process.env.STUB_DRIFT ?? 0));
EOF
git -C "$R" add -A
git -C "$R" commit -q -am dev
git -C "$R" branch -q -M develop

run() { # REF STUB_EXIT WORK_ROOT [STUB_UNEXPECTED] -> exit code
  HS_COMPAT_REPO=$R HS_COMPAT_REF=$1 HS_COMPAT_RESULTS=$T/results HS_COMPAT_STATUS_FILE=$T/state/nightly.prom \
    STUB_EXIT=$2 STUB_OUT=$T/ran WORK_ROOT=$3 STUB_UNEXPECTED=${4:-} bash "$NIGHTLY" > "$T/log" 2>&1
}

mkdir -p "$T/work"
run latest-release 0 "$T/work" 0; st=$?
check "latest-release exit" "$st" 0
check "unexpected cells 0" "$(metric hs_compat_nightly_unexpected_cells "$T/state/nightly.prom")" 0
check "latest-release picks v0.10.0" "$(cat "$T/ran")" "0.10.0"
check "status exit code" "$(metric hs_compat_nightly_last_exit_code "$T/state/nightly.prom")" 0
ok1=$(metric hs_compat_nightly_last_success_timestamp_seconds "$T/state/nightly.prom")
check "success time set" "$([ "${ok1:-0}" -gt 0 ] && echo yes)" yes
check "scratch and lock removed" "$(ls -A "$T/work")" ""

run develop 1 "$T/work" 3; st=$?
check "develop exit (unexpected cell)" "$st" 1
check "unexpected cells counted" "$(metric hs_compat_nightly_unexpected_cells "$T/state/nightly.prom")" 3
check "matrix output still logged" "$(grep -c '^Unexpected cells: 3\.' "$T/log")" 1
check "develop tests the branch" "$(cat "$T/ran")" "0.12.0-dev"
check "status exit code 1" "$(metric hs_compat_nightly_last_exit_code "$T/state/nightly.prom")" 1
check "success time kept" "$(metric hs_compat_nightly_last_success_timestamp_seconds "$T/state/nightly.prom")" "$ok1"
run1=$(metric hs_compat_nightly_last_run_timestamp_seconds "$T/state/nightly.prom")
check "run time set on exit 1" "$([ "${run1:-0}" -gt 0 ] && echo yes)" yes

# WORK_ROOT that cannot be written (stands in for a macOS privacy denial): exit 4, not "another run".
mkdir -p "$T/ro"; chmod 500 "$T/ro"
rm -f "$T/ran"
run develop 0 "$T/ro/work"; st=$?
check "unwritable WORK_ROOT exit" "$st" 4
check "unwritable WORK_ROOT message" "$(grep -c 'cannot write' "$T/log")" 1
check "no 'another nightly run' message" "$(grep -c 'another nightly run' "$T/log")" 0
check "matrix not run" "$([ -e "$T/ran" ] && echo ran || echo no)" no
check "status exit code 4" "$(metric hs_compat_nightly_last_exit_code "$T/state/nightly.prom")" 4
check "run time kept" "$(metric hs_compat_nightly_last_run_timestamp_seconds "$T/state/nightly.prom")" "$run1"
check "unexpected cells kept when the matrix did not run" "$(metric hs_compat_nightly_unexpected_cells "$T/state/nightly.prom")" 3
rm -f "$T/state/nightly.prom"
run develop 1 "$T/work"; st=$?
check "no summary, exit kept" "$st" 1
check "no summary and no earlier count: no metric" "$(grep -c hs_compat_nightly_unexpected_cells "$T/state/nightly.prom")" 0
check "no tmp file left" "$(ls "$T/state")" "nightly.prom"

# latest-release when the tags cannot be listed (repo missing or unreachable): exit 2 and say so,
# not "no vX.Y.Z tag found". A reachable repo with no release tag still says that.
rm -f "$T/ran"
HS_COMPAT_REPO=$T/no-such-repo HS_COMPAT_REF=latest-release HS_COMPAT_RESULTS=$T/results \
  STUB_EXIT=0 STUB_OUT=$T/ran WORK_ROOT=$T/work bash "$NIGHTLY" > "$T/log" 2>&1; st=$?
check "unlistable repo exit" "$st" 2
check "unlistable repo message" "$(grep -c 'could not list tags' "$T/log")" 1
check "unlistable repo is not 'no tag found'" "$(grep -c 'no vX.Y.Z tag found' "$T/log")" 0
git init -q "$T/notags"
HS_COMPAT_REPO=$T/notags HS_COMPAT_REF=latest-release HS_COMPAT_RESULTS=$T/results \
  STUB_EXIT=0 STUB_OUT=$T/ran WORK_ROOT=$T/work bash "$NIGHTLY" > "$T/log" 2>&1; st=$?
check "no-tag repo exit" "$st" 2
check "no-tag repo message" "$(grep -c 'no vX.Y.Z tag found' "$T/log")" 1
check "matrix not run without a tag" "$([ -e "$T/ran" ] && echo ran || echo no)" no

# Optional API contract check after the matrix (HS_COMPAT_API_URL).
drift_run() { # REF STUB_EXIT STUB_DRIFT -> exit code
  rm -f "$T/drift-arg"
  HS_COMPAT_REPO=$R HS_COMPAT_REF=$1 HS_COMPAT_RESULTS=$T/results HS_COMPAT_STATUS_FILE=$T/state/nightly.prom \
    HS_COMPAT_API_URL=http://hindsight.test:8888/ STUB_EXIT=$2 STUB_DRIFT=$3 STUB_DRIFT_OUT=$T/drift-arg \
    STUB_OUT=$T/ran WORK_ROOT=$T/work bash "$NIGHTLY" > "$T/log" 2>&1
}
drift_run develop 0 0; st=$?
check "contract clean exit" "$st" 0
check "contract checks the openapi URL" "$(cat "$T/drift-arg")" "check http://hindsight.test:8888/openapi.json"
drift_run develop 0 1; st=$?
check "contract drift exit" "$st" 5
check "status exit code 5" "$(metric hs_compat_nightly_last_exit_code "$T/state/nightly.prom")" 5
run5=$(metric hs_compat_nightly_last_run_timestamp_seconds "$T/state/nightly.prom")
check "run time set on exit 5" "$([ "${run5:-0}" -gt 0 ] && echo yes)" yes
drift_run develop 1 1; st=$?
check "matrix failure wins over drift" "$st" 1
drift_run develop 0 2; st=$?
check "unreachable API only warns" "$st" 0
check "unreachable API warning" "$(grep -c 'contract check could not run' "$T/log")" 1
drift_run latest-release 0 1; st=$?
check "ref without the script still passes" "$st" 0
check "ref without the script says so" "$(grep -c 'API contract check skipped' "$T/log")" 1
check "no contract check without the script" "$([ -e "$T/drift-arg" ] && echo ran || echo no)" no

# A run whose lock was taken over (a later run judged it stale and wrote its own pid) must not
# delete the other run's lock on exit.
L=$T/work/.hs-compat-nightly.lock
HS_COMPAT_REPO=$R HS_COMPAT_REF=develop HS_COMPAT_RESULTS=$T/results HS_COMPAT_STATUS_FILE=$T/state/nightly.prom \
  HS_COMPAT_PRE="echo 424242 > '$L/pid'" STUB_EXIT=0 STUB_OUT=$T/ran WORK_ROOT=$T/work \
  bash "$NIGHTLY" > "$T/log" 2>&1; st=$?
check "taken-over lock: exit" "$st" 0
check "taken-over lock: kept" "$(cat "$L/pid" 2>/dev/null)" 424242
check "taken-over lock: scratch removed" "$(ls -A "$T/work")" ".hs-compat-nightly.lock"
rm -rf "$L"

# Leftover runs. The nightly marks a run dir when the matrix reports that its copy failed; a
# later start copies marked dirs (with or without MATRIX.md) and deletes them after rc 0.
# Unmarked dirs (manual compat-matrix.sh runs) are left alone and not counted.
LM=.hs-compat-nightly-leftover
mkdir -p "$T/work/hs-compat-20261214-020000"; echo manual > "$T/work/hs-compat-20261214-020000/MATRIX.md"
STUB_RUN_DIR=$T/elsewhere/hs-compat-20261213-030000 run develop 1 "$T/work"
check "mark: dir outside WORK_ROOT not marked" "$(grep -c 'warning: not marking' "$T/log") $([ -e "$T/elsewhere/hs-compat-20261213-030000/$LM" ] && echo marked || echo no)" "1 no"
STUB_RUN_DIR=$T/work/hs-compat-20261213-020000 run develop 1 "$T/work"; st=$?
check "mark: exit kept" "$st" 1
check "mark: marker written" "$([ -f "$T/work/hs-compat-20261213-020000/$LM" ] && echo yes)" yes
check "mark: logged" "$(grep -c 'leftover run hs-compat-20261213-020000: marked' "$T/log")" 1
check "mark: manual dir not marked" "$([ -e "$T/work/hs-compat-20261214-020000/$LM" ] && echo marked || echo no)" no
check "mark: pending 1" "$(metric hs_compat_nightly_results_pending "$T/state/nightly.prom")" 1
mkdir -p "$T/work/hs-compat-20261215-020000"; : > "$T/work/hs-compat-20261215-020000/$LM"  # stopped early, no MATRIX.md

h=$(python3 -c 'import socket; print(socket.gethostname().split(".")[0])')
printf '#!/bin/sh\necho "no route to 192.168.1.41 from %s"; echo "in %s/x and /Users/admin1/y" >&2; exit 6\n' "$h" "$HOME" > "$T/put-fail"; chmod +x "$T/put-fail"
RESULTS_PUT=$T/put-fail run develop 0 "$T/work"; st=$?
check "failed copy: exit unchanged" "$st" 0
check "failed copy: both marked dirs kept" "$(find "$T/work" -maxdepth 2 -name "$LM" | wc -l | tr -d ' ')" 2
check "failed copy: rc logged" "$(grep -c 'copy failed (rc=6), kept' "$T/log")" 2
check "failed copy: output logged and masked" "$(grep -c '^results-put: no route to <ip> from' "$T/log") $(grep -c '^results-put: in ~/x and /Users/<user>/y$' "$T/log")" "2 2"
if [ "${#h}" -ge 3 ]; then check "failed copy: host name masked" "$(grep -c "from <host>\$" "$T/log")" 2; fi
check "failed copy: pending 2" "$(metric hs_compat_nightly_results_pending "$T/state/nightly.prom")" 2
run develop 0 "$T/ro/work"
check "unwritable WORK_ROOT: pending kept" "$(metric hs_compat_nightly_results_pending "$T/state/nightly.prom")" 2

RESULTS_PUT="$T/No Such/put.sh" run develop 0 "$T/work"
check "split RESULTS_PUT that is no command: says so" "$(grep -c "is not an executable file, and its first word" "$T/log")" 2
check "split RESULTS_PUT that is no command: rc 2, kept" "$(grep -c 'copy failed (rc=2), kept' "$T/log")" 2
printf '#!/bin/sh\n/bin/sleep 39 &\nwait\n' > "$T/put-hang"; chmod +x "$T/put-hang"
t0=$(date +%s)
RESULTS_PUT=$T/put-hang RESULTS_PUT_TIMEOUT=2 run develop 0 "$T/work"
took=$(( $(date +%s) - t0 ))
check "hanging copy: stopped as rc 124" "$(grep -c 'copy failed (rc=124), kept' "$T/log")" 2
check "hanging copy: does not block the night" "$([ "$took" -lt 30 ] && echo yes || echo "no (${took}s)")" yes
if command -v pgrep > /dev/null; then check "hanging copy: child stopped" "$(pgrep -f '/bin/sleep 39' | wc -l | tr -d ' ')" 0; fi

mkdir -p "$T/Put Dir"
# shellcheck disable=SC2016 # $1/$2 belong to the stub
printf '#!/bin/sh\nmkdir -p "$2" && cp -R "$1" "$2"\n' > "$T/Put Dir/put"; chmod +x "$T/Put Dir/put"
rm -rf "$T/results"
RESULTS_PUT="$T/Put Dir/put" run develop 0 "$T/work"; st=$?
check "copy with a spaced RESULTS_PUT path: exit" "$st" 0
check "leftover with MATRIX.md copied" "$(cat "$T/results/hs-compat-20261213-020000/MATRIX.md" 2>/dev/null)" red
check "leftover without MATRIX.md copied" "$([ -d "$T/results/hs-compat-20261215-020000" ] && echo yes)" yes
check "leftovers deleted after rc 0, manual dir kept" "$(ls "$T/work")" "hs-compat-20261214-020000"
check "leftovers logged" "$(grep -c 'copied (rc=0), deleted' "$T/log")" 2
copied_at=$(grep -n 'copied (rc=0), deleted' "$T/log" | head -n 1 | cut -d: -f1); fetched_at=$(grep -n '^package commit' "$T/log" | cut -d: -f1)
check "leftovers copied before the fetch" "$([ "${copied_at:-9999}" -lt "${fetched_at:-0}" ] && echo yes)" yes
check "pending 0, manual dir not counted" "$(metric hs_compat_nightly_results_pending "$T/state/nightly.prom")" 0
rm -rf "$T/work/hs-compat-20261214-020000"

# The installed script's sha256, every start that writes the status file (also exit 4).
want_sha=$({ sha256sum "$NIGHTLY" 2>/dev/null || shasum -a 256 "$NIGHTLY"; } | cut -c1-64)
check "script info: sha256 of the installed file" "$(grep -c "^hs_compat_nightly_script_info{sha256=\"$want_sha\"} 1\$" "$T/state/nightly.prom")" 1
run develop 0 "$T/ro/work"
check "script info: also on exit 4" "$(grep -c "^hs_compat_nightly_script_info{sha256=\"$want_sha\"} 1\$" "$T/state/nightly.prom")" 1

# Installed-script drift. The repo's history holds two versions of compat-nightly.sh; the
# installed copy (what runs) is v1 (older: outdated 1), v2 (the ref's: 0) or v3 (not in the
# history, e.g. installed from develop while the nightly tests a release: 0).
S=$T/drift
git init -q "$S"; git -C "$S" config user.email t@t; git -C "$S" config user.name t
mkdir -p "$S/scripts"; cp "$R/scripts/compat-matrix.sh" "$R/package.json" "$S/"; mv "$S/compat-matrix.sh" "$S/scripts/"
for v in 1 2 3; do mkdir -p "$T/inst$v"; { cat "$NIGHTLY"; echo "# v$v"; } > "$T/inst$v/compat-nightly.sh"; done
for v in 1 2; do cp "$T/inst$v/compat-nightly.sh" "$S/scripts/"; git -C "$S" add -A; git -C "$S" commit -q -m "v$v"; done
git -C "$S" branch -q -M main
drift() { # INSTALLED_VERSION -> exit code
  HS_COMPAT_REPO=$S HS_COMPAT_REF=main HS_COMPAT_RESULTS=$T/results HS_COMPAT_STATUS_FILE=$T/state/nightly.prom \
    STUB_EXIT=0 STUB_OUT=$T/ran WORK_ROOT=$T/work bash "$T/inst$1/compat-nightly.sh" > "$T/log" 2>&1
}
drift 2; st=$?
check "same script: exit" "$st" 0
check "same script: outdated 0" "$(metric hs_compat_nightly_script_outdated "$T/state/nightly.prom")" 0
check "same script: logged" "$(grep -c 'installed compat-nightly.sh: same as main' "$T/log")" 1
drift 1; st=$?
check "older script: exit unchanged" "$st" 0
check "older script: outdated 1" "$(metric hs_compat_nightly_script_outdated "$T/state/nightly.prom")" 1
check "older script: logged" "$(grep -c 'is older than the one at main' "$T/log")" 1
drift 3
check "script not in history: outdated 0" "$(metric hs_compat_nightly_script_outdated "$T/state/nightly.prom")" 0
check "script not in history: logged" "$(grep -c 'is not in the history of main' "$T/log")" 1
drift 1; HS_COMPAT_REPO=$T/no-such-repo HS_COMPAT_REF=main HS_COMPAT_RESULTS=$T/results HS_COMPAT_STATUS_FILE=$T/state/nightly.prom \
  WORK_ROOT=$T/work bash "$T/inst1/compat-nightly.sh" > "$T/log" 2>&1
check "fetch failed: outdated kept" "$(metric hs_compat_nightly_script_outdated "$T/state/nightly.prom")" 1
check "drift: scratch and lock removed" "$(ls -A "$T/work")" ""

echo "compat-nightly tests: $([ "$fails" = 0 ] && echo PASS || echo "FAIL ($fails)")"
[ "$fails" = 0 ]
