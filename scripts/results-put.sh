#!/usr/bin/env bash
# Copies a results dir with $RESULTS_PUT for compat-matrix.sh and live-proof.sh --results-dest.
#
#   scripts/results-put.sh SRC DEST
#
# RESULTS_PUT is run as one word when it names an executable file (so a path with spaces
# works), otherwise split on spaces into a command and its arguments; when that first word is
# not a command it says so and exits 2 without trying. Up to RESULTS_PUT_TRIES tries (default
# 3), RESULTS_PUT_WAIT seconds apart (default 60); a try still running after
# RESULTS_PUT_TIMEOUT seconds (default 1800) is stopped with its child processes and counts as
# rc 124. Its stdout and stderr go to this script's stdout, each line prefixed "results-put: ".
# Masked in those lines: $HOME (as ~), other /Users/<name> and /home/<name> path starts, this
# host's name, "Bearer <token>" and IPv4 addresses other than 127.x. Nothing else is: this is
# not the live-proof.sh redaction (live-proof.sh passes these lines through it as well).
# The last line is "results-put: rc=RC after T of TRIES tries".
# Exit: the last rc of RESULTS_PUT, 2 on bad usage or settings.
set -u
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
usage() { sed -n '2,17p' "$0" >&2; exit 2; }
[ $# -eq 2 ] && [ -n "${RESULTS_PUT:-}" ] || usage
tries=${RESULTS_PUT_TRIES:-3}; wait=${RESULTS_PUT_WAIT:-60}; limit=${RESULTS_PUT_TIMEOUT:-1800}
for v in "RESULTS_PUT_TRIES=$tries" "RESULTS_PUT_WAIT=$wait" "RESULTS_PUT_TIMEOUT=$limit"; do
  case "${v#*=}" in ''|*[!0-9]*) echo "${v%%=*} must be a whole number, not '${v#*=}'" | mask; exit 2 ;; esac
done
[ "$tries" -ge 1 ] && [ "$limit" -ge 1 ] || { echo "RESULTS_PUT_TRIES and RESULTS_PUT_TIMEOUT must be at least 1" | mask; exit 2; }
if [ -f "$RESULTS_PUT" ] && [ -x "$RESULTS_PUT" ]; then
  cmd=("$RESULTS_PUT")
else
  read -r -a cmd <<< "$RESULTS_PUT"
  if ! command -v "${cmd[0]}" > /dev/null 2>&1; then
    echo "RESULTS_PUT is not an executable file, and its first word '${cmd[0]}' is not a command: $RESULTS_PUT" | mask
    exit 2
  fi
fi
# kill_tree PID: TERM PID and its descendants (pgrep -P where present, else PID alone).
kill_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$c"; done
  kill -TERM "$1" 2>/dev/null
}
# one_try SRC DEST: run cmd in the background and poll it once a second (/bin/sleep, so a
# test's stub sleep on PATH sees only the wait between tries).
one_try() {
  local pid n=0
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
try=1
while :; do
  echo "try $try/$tries: $RESULTS_PUT SRC DEST" | mask
  one_try "$1" "$2" 2>&1 | mask
  rc=${PIPESTATUS[0]}
  if [ "$rc" = 0 ] || [ "$try" -ge "$tries" ]; then break; fi
  echo "rc=$rc, next try in ${wait}s" | mask
  sleep "$wait"
  try=$((try + 1))
done
echo "rc=$rc after $try of $tries tries" | mask
exit "$rc"
