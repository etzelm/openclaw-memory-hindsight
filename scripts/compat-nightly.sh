#!/usr/bin/env bash
# Nightly compatibility run, meant for launchd (see docs/compat-matrix.md). Fetches this package
# at HS_COMPAT_REF from HS_COMPAT_REPO into a fresh scratch dir, runs scripts/compat-matrix.sh
# from that checkout (so the harness and the plugin are the tested ref), copies the run dir to
# HS_COMPAT_RESULTS and deletes the scratch dir.
#
# Environment:
#   HS_COMPAT_REPO     git URL or path of this package (required)
#   HS_COMPAT_REF      ref to fetch (default develop). latest-release fetches the highest
#                      vX.Y.Z tag in HS_COMPAT_REPO, so the run tests the latest release. The
#                      harness then runs from that tag with the run's credentials, so anyone who
#                      can push a vX.Y.Z tag there can run code with them: keep a tag ruleset on
#                      (RELEASING.md, one-time setup step 4) or use a mirror only you can write.
#   HS_COMPAT_RESULTS  results destination, passed to --results-dest (required)
#   HS_COMPAT_ARGS     extra compat-matrix.sh arguments, split on spaces (token and key files)
#   HS_COMPAT_PRE      optional command run first, for example one that refreshes a mirror
#   HS_COMPAT_STATUS_FILE  optional Prometheus textfile (*.prom): last attempt, last run, last
#                      success, exit code, unexpected cells of the last matrix, leftover runs
#                      not yet copied, installed script outdated. Rewritten by every start except one that finds another
#                      run holding the lock (that start leaves it alone); a start that cannot
#                      write WORK_ROOT writes it with exit code 4 before it reaches the lock.
#   HS_COMPAT_API_URL  optional Hindsight base URL. After the matrix, its /openapi.json is compared
#                      with the recorded API contract (scripts/api-contract.mjs in the tested ref).
#                      Drift in something the plugin uses turns an all-green run into exit 5; an
#                      unreachable URL, or a ref without the script, only logs.
#   WORK_ROOT          scratch parent (default ~/work)
#   RESULTS_PUT        copy command for the results (default cp -R): an executable file (a path
#                      with spaces is fine) or a command line split on spaces
#   RESULTS_PUT_TIMEOUT  seconds a leftover copy may run before it is stopped (default 1800)
# Leftover runs: when the matrix reports that its results copy failed ("matrix: DIR (copy to
# ... failed; ...)"), this script puts a .hs-compat-nightly-leftover file in DIR. Every later
# start, past the lock, copies each such WORK_ROOT/hs-compat-<date> dir to HS_COMPAT_RESULTS
# again and deletes it only when the copy returns 0. Run dirs of manual compat-matrix.sh runs
# have no marker and are left alone. hs_compat_nightly_results_pending counts the marked dirs
# left in WORK_ROOT when this start ends.
# Installed script: hs_compat_nightly_script_info{sha256="..."} 1 names the sha256 of this file
# on every start that writes the status file, so an alert can compare it with the pinned sum of
# the install procedure. After the fetch, hs_compat_nightly_script_outdated is 1 when this file
# is an older version of scripts/compat-nightly.sh in the history of the fetched ref (install
# it again), and 0 when it equals the ref's copy or is not in that history (for example
# installed from develop while the nightly tests the latest release).
# One run at a time per WORK_ROOT: a second start while one runs (the agent loaded in two launchd
# domains, or a manual kickstart) logs that and exits 0. The lock is stale, and replaced with a
# log line, when its pid is not running this same script (command line ending in this script's
# path) or when it is older than HS_COMPAT_LOCK_MAX_MIN minutes (default 720, 12 h).
#   HS_COMPAT_LOCK_MAX_MIN  lock age after which it counts as stale
# Exit: the compat-matrix.sh exit code, 2 when the checkout could not be fetched, 4 when
# WORK_ROOT cannot be written (on macOS often a privacy denial, see docs/compat-matrix.md), 5 when
# the matrix passed but the Hindsight API drifted from the recorded contract.
set -u
umask 077
: "${HS_COMPAT_REPO:?set HS_COMPAT_REPO}" "${HS_COMPAT_RESULTS:?set HS_COMPAT_RESULTS}"
REF=${HS_COMPAT_REF:-develop}
WORK_ROOT=${WORK_ROOT:-$HOME/work}
export WORK_ROOT
STATUS=${HS_COMPAT_STATUS_FILE:-}
UNEXPECTED=""  # "Unexpected cells: N." from this start's matrix output, when it ran that far
OUTDATED=""    # 0 or 1 once this start compared the installed script with the fetched ref
PAST_LOCK=""   # set once this start holds the lock, so it may count leftover runs
LOCK=$WORK_ROOT/.hs-compat-nightly.lock
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
LOCK_MAX_MIN=${HS_COMPAT_LOCK_MAX_MIN:-720}
LEFTOVER=.hs-compat-nightly-leftover  # marker file in a nightly run dir whose copy failed
SELF_SHA=$({ sha256sum "$SELF" 2>/dev/null || shasum -a 256 "$SELF" 2>/dev/null; } | sed -n '1s/^\([0-9a-f]\{64\}\) .*/\1/p')
now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# write_status EXIT: rewrites STATUS atomically. The run and success times carry over from the
# previous file unless this start ran the matrix (exit 0, 1 or 3) or passed (exit 0). So does the
# unexpected cell count unless this start's matrix printed one.
write_status() {
  [ -n "$STATUS" ] || return 0
  local st=$1 now prev_run prev_ok unexp outdated pending tmp
  now=$(date +%s)
  prev_run=$(sed -n 's/^hs_compat_nightly_last_run_timestamp_seconds \([0-9][0-9]*\)$/\1/p' "$STATUS" 2>/dev/null)
  prev_ok=$(sed -n 's/^hs_compat_nightly_last_success_timestamp_seconds \([0-9][0-9]*\)$/\1/p' "$STATUS" 2>/dev/null)
  case "$st" in 0|1|3|5) prev_run=$now ;; esac
  [ "$st" = 0 ] && prev_ok=$now
  unexp=${UNEXPECTED:-$(sed -n 's/^hs_compat_nightly_unexpected_cells \([0-9][0-9]*\)$/\1/p' "$STATUS" 2>/dev/null)}
  outdated=${OUTDATED:-$(sed -n 's/^hs_compat_nightly_script_outdated \([01]\)$/\1/p' "$STATUS" 2>/dev/null)}
  if [ -n "$PAST_LOCK" ]; then pending=$(count_pending)
  else pending=$(sed -n 's/^hs_compat_nightly_results_pending \([0-9][0-9]*\)$/\1/p' "$STATUS" 2>/dev/null); fi
  tmp="$STATUS.tmp"
  mkdir -p "$(dirname "$STATUS")" 2>/dev/null
  if {
    echo "# HELP hs_compat_nightly_last_attempt_timestamp_seconds Unix time compat-nightly.sh last started without finding another run holding its lock."
    echo "# TYPE hs_compat_nightly_last_attempt_timestamp_seconds gauge"
    echo "hs_compat_nightly_last_attempt_timestamp_seconds $now"
    echo "# HELP hs_compat_nightly_last_run_timestamp_seconds Unix time the compat matrix last ran to the end (exit 0, 1 or 3)."
    echo "# TYPE hs_compat_nightly_last_run_timestamp_seconds gauge"
    echo "hs_compat_nightly_last_run_timestamp_seconds ${prev_run:-0}"
    echo "# HELP hs_compat_nightly_last_success_timestamp_seconds Unix time the compat matrix last had every cell as expected (exit 0)."
    echo "# TYPE hs_compat_nightly_last_success_timestamp_seconds gauge"
    echo "hs_compat_nightly_last_success_timestamp_seconds ${prev_ok:-0}"
    echo "# HELP hs_compat_nightly_last_exit_code Exit code of the last compat-nightly.sh start (0 ok, 1 unexpected cell, 2 fetch or usage, 3 partial, 4 WORK_ROOT not writable, 5 API drift)."
    echo "# TYPE hs_compat_nightly_last_exit_code gauge"
    echo "hs_compat_nightly_last_exit_code $st"
    if [ -n "$unexp" ]; then
      echo "# HELP hs_compat_nightly_unexpected_cells Unexpected cells in the last compat matrix that printed its summary (0 when every cell was as expected)."
      echo "# TYPE hs_compat_nightly_unexpected_cells gauge"
      echo "hs_compat_nightly_unexpected_cells $unexp"
    fi
    if [ -n "$pending" ]; then
      echo "# HELP hs_compat_nightly_results_pending Nightly run dirs whose results copy is not done, left in WORK_ROOT when the last start that held the lock ended."
      echo "# TYPE hs_compat_nightly_results_pending gauge"
      echo "hs_compat_nightly_results_pending $pending"
    fi
    if [ -n "$outdated" ]; then
      echo "# HELP hs_compat_nightly_script_outdated 1 when the installed compat-nightly.sh is an older version of the one in the fetched ref's history, else 0."
      echo "# TYPE hs_compat_nightly_script_outdated gauge"
      echo "hs_compat_nightly_script_outdated $outdated"
    fi
    if [ -n "$SELF_SHA" ]; then
      echo "# HELP hs_compat_nightly_script_info sha256 of the installed compat-nightly.sh that wrote this file (always 1)."
      echo "# TYPE hs_compat_nightly_script_info gauge"
      echo "hs_compat_nightly_script_info{sha256=\"$SELF_SHA\"} 1"
    fi
  } > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$STATUS" 2>/dev/null || echo "warning: could not write $STATUS"
  else
    rm -f "$tmp" 2>/dev/null
    echo "warning: could not write $STATUS"
  fi
}

# mask: log lines of a copy command, each prefixed "results-put: ", with the masking of
# scripts/results-put.sh: $HOME as ~, other /Users/<name> and /home/<name> path starts, this
# host's name, "Bearer <token>" and IPv4 addresses other than 127.x. Nothing else.
mask() {
  python3 -c '
import os, re, socket, sys
home = os.environ.get("HOME", "")
hosts = {h for h in (socket.gethostname(), socket.gethostname().split(".")[0]) if len(h) >= 3}
for line in sys.stdin:
    if home: line = line.replace(home, "~")
    line = re.sub(r"(?<![A-Za-z0-9._~/-])/(Users|home)/(?!\.)[A-Za-z0-9._-]+", r"/\1/<user>", line)
    for h in sorted(hosts, key=len, reverse=True):
        line = re.sub(r"(?<![A-Za-z0-9.-])" + re.escape(h) + r"(?![A-Za-z0-9-])", "<host>", line)
    line = re.sub(r"(Bearer\s+)[^\s\"]+", r"\1<redacted>", line)
    line = re.sub(r"\b(?!127\.)(\d{1,3}\.){3}\d{1,3}\b", "<ip>", line)
    sys.stdout.write("results-put: " + line)
    sys.stdout.flush()
'
}
count_pending() {
  local d n=0
  for d in "$WORK_ROOT"/hs-compat-[0-9]*; do [ -f "$d/$LEFTOVER" ] && n=$((n + 1)); done
  echo "$n"
}
# kill_tree PID: TERM PID and its descendants (pgrep -P where present, else PID alone).
kill_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
  kill -TERM "$1" 2>/dev/null
}
# put_once SRC DEST: one copy with RESULTS_PUT (as scripts/results-put.sh runs it) or cp -R,
# stopped with its children after RESULTS_PUT_TIMEOUT seconds (rc 124). rc 2 when RESULTS_PUT
# is neither an executable file nor a command line whose first word is a command.
put_once() {
  local limit=${RESULTS_PUT_TIMEOUT:-1800} pid n=0
  local -a cmd
  case "$limit" in ''|*[!0-9]*|0) echo "RESULTS_PUT_TIMEOUT must be a whole number of seconds, at least 1, not '$limit'"; return 2 ;; esac
  if [ -z "${RESULTS_PUT:-}" ]; then
    mkdir -p "$2" && cp -R "$1" "$2"; return
  elif [ -f "$RESULTS_PUT" ] && [ -x "$RESULTS_PUT" ]; then
    cmd=("$RESULTS_PUT")
  else
    read -r -a cmd <<< "$RESULTS_PUT"
    command -v "${cmd[0]}" > /dev/null 2>&1 || {
      echo "RESULTS_PUT is not an executable file, and its first word '${cmd[0]}' is not a command: $RESULTS_PUT"; return 2; }
  fi
  "${cmd[@]}" "$1" "$2" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$n" -ge "$limit" ]; then
      echo "still running after ${limit}s; stopping it"
      kill_tree "$pid"; wait "$pid" 2>/dev/null
      return 124
    fi
    /bin/sleep 1; n=$((n + 1))
  done
  wait "$pid"
}
# recover_leftovers: copy each marked run dir again; delete it only after rc 0.
recover_leftovers() {
  local d rc
  for d in "$WORK_ROOT"/hs-compat-[0-9]*; do
    [ -f "$d/$LEFTOVER" ] || continue
    echo "leftover run $(basename "$d"): copying to $HS_COMPAT_RESULTS"
    put_once "$d" "$HS_COMPAT_RESULTS/" 2>&1 | mask; rc=${PIPESTATUS[0]}
    if [ "$rc" = 0 ]; then rm -rf "$d"; echo "leftover run $(basename "$d"): copied (rc=0), deleted"
    else echo "leftover run $(basename "$d"): copy failed (rc=$rc), kept"; fi
  done
}
# mark_leftover: the matrix printed "matrix: DIR (copy to DEST failed; copy it and delete it)"
# (every compat-matrix.sh version since v0.10.0); mark DIR when it is a run dir in WORK_ROOT.
mark_leftover() {
  local d
  d=$(sed -n 's/^matrix: \(.*\) (copy to .* failed; copy it and delete it)$/\1/p' "$D/matrix.out" | tail -n 1)
  [ -n "$d" ] || return 0
  case "$d" in "$WORK_ROOT"/hs-compat-[0-9]*) ;; *) echo "warning: not marking $d: not a run dir in $WORK_ROOT"; return 0 ;; esac
  case "${d#"$WORK_ROOT"/}" in */*) echo "warning: not marking $d: not a run dir in $WORK_ROOT"; return 0 ;; esac
  if [ -d "$d" ] && : > "$d/$LEFTOVER"; then echo "leftover run $(basename "$d"): marked; the next start copies it again"; fi
}
# check_script: set OUTDATED from the installed file (SELF) and the fetched ref. Blob ids only,
# so the history fetch needs no file contents (--filter=blob:none).
check_script() {
  local mine theirs
  mine=$(git hash-object "$SELF" 2>/dev/null) || return 0
  theirs=$(git -C "$D/repo" rev-parse -q --verify HEAD:scripts/compat-nightly.sh 2>/dev/null) \
    || { echo "script check skipped: $REF has no scripts/compat-nightly.sh"; return 0; }
  if [ "$mine" = "$theirs" ]; then OUTDATED=0; echo "installed compat-nightly.sh: same as $REF"; return 0; fi
  if ! { git init -q --bare "$D/hist" && git -C "$D/hist" fetch -q --filter=blob:none "$HS_COMPAT_REPO" "$REF"; } 2>/dev/null; then
    echo "warning: script check: could not fetch the history of $REF"; return 0
  fi
  if git -C "$D/hist" log --format= --raw --no-abbrev FETCH_HEAD -- scripts/compat-nightly.sh 2>/dev/null \
    | awk '{ print $3; print $4 }' | grep -qx "$mine"; then
    OUTDATED=1
    echo "installed compat-nightly.sh (blob ${mine:0:10}) is older than the one at $REF (${theirs:0:10}): install it again (docs/compat-matrix.md)"
  else
    OUTDATED=0
    echo "installed compat-nightly.sh (blob ${mine:0:10}) is not in the history of $REF (newer, or a local copy)"
  fi
}

# A LaunchAgent started by a process without access to WORK_ROOT's volume (on macOS a job
# bootstrapped from cron after a reboot has no access to an external disk) cannot create the
# lock. Say so instead of reporting it as another run holding the lock.
probe=""
if ! mkdir -p "$WORK_ROOT" 2>/dev/null || ! probe=$(mktemp -d "$WORK_ROOT/.hs-compat-probe.XXXXXX" 2>/dev/null); then
  echo "== $(now_utc) cannot write $WORK_ROOT; not starting. On macOS this is usually a privacy"
  echo "   denial: start the job through a binary with Full Disk Access (docs/compat-matrix.md)."
  write_status 4
  exit 4
fi
rmdir "$probe"

# holds_lock PID: PID is another process running this script (its command line ends in SELF).
# After a reboot an old pid can belong to anything, so a substring match is not enough.
holds_lock() {
  local cmd
  [ -n "$1" ] && [ "$1" != "$$" ] || return 1
  cmd=$(ps -p "$1" -o command= 2>/dev/null) || return 1
  case "$cmd" in "$SELF"|*" $SELF") return 0 ;; esac
  return 1
}
if ! mkdir "$LOCK" 2>/dev/null; then
  pid=$(cat "$LOCK/pid" 2>/dev/null)
  # The other copy may not have written its pid yet.
  [ -n "$pid" ] || { sleep 2; pid=$(cat "$LOCK/pid" 2>/dev/null); }
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +"$LOCK_MAX_MIN" 2>/dev/null)" ]; then
    echo "removing a stale lock (older than $LOCK_MAX_MIN min, pid ${pid:-unknown})"
  elif holds_lock "$pid"; then
    echo "== $(now_utc) another nightly run (pid $pid) holds $LOCK; not starting"
    exit 0
  else
    echo "removing a stale lock (pid ${pid:-unknown} is not running $SELF)"
  fi
  rm -rf "$LOCK"
  mkdir "$LOCK" 2>/dev/null || { echo "== $(now_utc) another nightly run took $LOCK; not starting"; exit 0; }
fi
echo "$$" > "$LOCK/pid"
D=$(mktemp -d "$WORK_ROOT/hs-compat-nightly.XXXXXX") || { rm -rf "$LOCK"; write_status 4; exit 4; }
# Remove the lock only while it is still ours: a later run may have judged it stale and taken it.
trap 'st=$?; rm -rf "$D"; [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ] && rm -rf "$LOCK"; write_status "$st"; exit "$st"' EXIT
echo "== $(now_utc) nightly ref=$REF"
PAST_LOCK=1
recover_leftovers
if [ -n "${HS_COMPAT_PRE:-}" ]; then
  bash -c "$HS_COMPAT_PRE" || echo "warning: HS_COMPAT_PRE failed; testing the last fetched $REF"
fi
if [ "$REF" = latest-release ]; then
  # A failed listing is not "no tags": say which one it was.
  tags=$(git ls-remote --tags --refs "$HS_COMPAT_REPO" 'v*' 2>/dev/null) \
    || { echo "could not list tags in $HS_COMPAT_REPO"; exit 2; }
  tag=$(printf '%s\n' "$tags" | sed 's#^.*refs/tags/##' \
    | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -t. -k1.2,1n -k2,2n -k3,3n | tail -n 1)
  [ -n "$tag" ] || { echo "no vX.Y.Z tag found in $HS_COMPAT_REPO"; exit 2; }
  echo "latest release $tag"
  REF=refs/tags/$tag
fi
{ git init -q "$D/repo" && git -C "$D/repo" fetch -q --depth 1 "$HS_COMPAT_REPO" "$REF" \
  && git -C "$D/repo" -c advice.detachedHead=false checkout -q FETCH_HEAD; } || { echo "fetch of $REF failed"; exit 2; }
check_script
echo "package commit $(git -C "$D/repo" rev-parse --short=10 HEAD) version $(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$D/repo/package.json")"
# The matrix prints its summary ("Unexpected cells: N.") to stdout; keep a copy to read N.
# shellcheck disable=SC2086 # HS_COMPAT_ARGS is a space-separated argument list by design
{ "$D/repo/scripts/compat-matrix.sh" --plugin "$D/repo" --results-dest "$HS_COMPAT_RESULTS" ${HS_COMPAT_ARGS:-}
  echo $? > "$D/matrix.exit"; } | tee "$D/matrix.out"
matrix=$(cat "$D/matrix.exit" 2>/dev/null); matrix=${matrix:-1}
UNEXPECTED=$(sed -n 's/^Unexpected cells: \([0-9][0-9]*\)\..*/\1/p' "$D/matrix.out" | tail -n 1)
mark_leftover
if [ -n "${HS_COMPAT_API_URL:-}" ]; then
  if [ -f "$D/repo/scripts/api-contract.mjs" ]; then
    node "$D/repo/scripts/api-contract.mjs" check "${HS_COMPAT_API_URL%/}/openapi.json"
    drift=$?
    case "$drift" in
      0) ;;
      1) [ "$matrix" = 0 ] && matrix=5 ;;
      *) echo "warning: the API contract check could not run (exit $drift)" ;;
    esac
  else
    echo "API contract check skipped: the tested ref has no scripts/api-contract.mjs"
  fi
fi
exit "$matrix"
