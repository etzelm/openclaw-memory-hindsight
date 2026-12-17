#!/usr/bin/env bash
# Tests for scripts/results-put.sh with a stub RESULTS_PUT: retries, wait, final rc, logged and
# masked output, settings, paths with spaces, the per-try timeout, and the two callers. A stub
# sleep on PATH records the wait, so nothing sleeps. Run: bash scripts/results-put.test.sh
# shellcheck disable=SC2016 # the single-quoted $1/$2 belong to the stub scripts written here
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
PUT=$HERE/results-put.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/hs-put-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$3] got [$2]"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin" "$T/src"
printf '#!/bin/sh\necho "$1" >> "%s/slept"\n' "$T" > "$T/bin/sleep"
# put.sh FAILS SRC DEST: fails (rc 7) on its first FAILS calls, then copies. Prints to both streams.
cat > "$T/put.sh" <<STUB
#!/usr/bin/env bash
n=\$(cat "$T/calls" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$T/calls"
echo "copy \$2 to \$3 via 192.168.1.41 and 127.0.0.1"
echo "home \$HOME/x" >&2
[ "\$n" -gt "\$1" ] || exit 7
mkdir -p "\$3" && cp -R "\$2" "\$3"
STUB
chmod +x "$T/bin/sleep" "$T/put.sh"
run() { # FAILS [env...] -> exit code; output in $T/log
  local f=$1; shift
  rm -f "$T/calls" "$T/slept"; rm -rf "$T/dest"
  env PATH="$T/bin:$PATH" RESULTS_PUT="$T/put.sh $f" "$@" bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1
}

run 0; st=$?
check "first try: exit 0" "$st" 0
check "first try: one call" "$(cat "$T/calls")" 1
check "first try: copied" "$([ -d "$T/dest/src" ] && echo yes)" yes
check "first try: no wait" "$([ -e "$T/slept" ] && echo slept || echo no)" no
check "first try: final rc line" "$(tail -n 1 "$T/log")" "results-put: rc=0 after 1 of 3 tries"

run 2; st=$?
check "two fails: exit 0" "$st" 0
check "two fails: three calls" "$(cat "$T/calls")" 3
check "two fails: waits 60 s by default" "$(tr '\n' ' ' < "$T/slept")" "60 60 "
check "two fails: retry lines" "$(grep -c '^results-put: rc=7, next try in 60s$' "$T/log")" 2
check "two fails: final rc line" "$(tail -n 1 "$T/log")" "results-put: rc=0 after 3 of 3 tries"

run 9 RESULTS_PUT_WAIT=0; st=$?
check "always fails: exit is the last rc" "$st" 7
check "always fails: three calls" "$(cat "$T/calls")" 3
check "always fails: wait overridable" "$(tr '\n' ' ' < "$T/slept")" "0 0 "
check "always fails: final rc line" "$(tail -n 1 "$T/log")" "results-put: rc=7 after 3 of 3 tries"

run 9 RESULTS_PUT_TRIES=1; st=$?
check "one try: exit 7" "$st" 7
check "one try: no wait" "$([ -e "$T/slept" ] && echo slept || echo no)" no

run 0
check "stdout logged, LAN IP masked, loopback kept" "$(grep -c '^results-put: copy .* via <ip> and 127\.0\.0\.1$' "$T/log")" 1
check "stderr logged, HOME masked" "$(grep -c '^results-put: home ~/x$' "$T/log")" 1
check "no raw LAN IP" "$(grep -c '192\.168\.1\.41' "$T/log")" 0
check "every line prefixed" "$(grep -vc '^results-put: ' "$T/log")" 0

env -u RESULTS_PUT bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1; st=$?
check "no RESULTS_PUT: usage exit" "$st" 2

# Settings that are not whole numbers fail at once instead of looping.
for bad in RESULTS_PUT_TRIES=x RESULTS_PUT_TRIES=0 RESULTS_PUT_WAIT=1m RESULTS_PUT_TIMEOUT=-5; do
  run 0 "$bad"; st=$?
  check "$bad: usage exit" "$st" 2
  check "$bad: not tried" "$([ -e "$T/calls" ] && echo tried || echo no)" no
done
check "bad setting: says which" "$(grep -c 'RESULTS_PUT_TIMEOUT must be a whole number' "$T/log")" 1

# An executable path with spaces runs as one word; a split path that is no command fails loudly.
mkdir -p "$T/App Support"
printf '#!/bin/sh\necho "spaced $1"; mkdir -p "$2" && cp -R "$1" "$2"\n' > "$T/App Support/put"; chmod +x "$T/App Support/put"
rm -rf "$T/dest"; RESULTS_PUT="$T/App Support/put" bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1; st=$?
check "path with spaces: exit 0" "$st" 0
check "path with spaces: copied" "$([ -d "$T/dest/src" ] && echo yes)" yes
RESULTS_PUT="$T/No Such/put.sh" bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1; st=$?
check "split path that is no command: exit 2" "$st" 2
check "split path that is no command: says so" "$(grep -c "is not an executable file, and its first word" "$T/log")" 1
check "split path that is no command: no try" "$(grep -c 'try 1/' "$T/log")" 0

# A try that hangs is stopped after RESULTS_PUT_TIMEOUT with its children, as rc 124.
printf '#!/bin/sh\n/bin/sleep 37 &\nwait\n' > "$T/hang"; chmod +x "$T/hang"
t0=$(date +%s)
env PATH="$T/bin:$PATH" RESULTS_PUT="$T/hang" RESULTS_PUT_TIMEOUT=2 RESULTS_PUT_TRIES=2 RESULTS_PUT_WAIT=0 \
  bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1; st=$?
took=$(( $(date +%s) - t0 ))
check "hang: rc 124" "$st" 124
check "hang: both tries stopped" "$(grep -c 'still running after 2s; stopping it' "$T/log")" 2
check "hang: done well before the child's 37 s" "$([ "$took" -lt 20 ] && echo yes || echo "no (${took}s)")" yes
if command -v pgrep > /dev/null; then
  check "hang: child stopped too" "$(pgrep -f '/bin/sleep 37' | wc -l | tr -d ' ')" 0
fi

# Masking beyond HOME and IPs: other users' homes, this host's name, Bearer tokens.
h=$(python3 -c 'import socket; print(socket.gethostname().split(".")[0])')
printf '#!/bin/sh\necho "from /Users/admin1/x on %s with Authorization: Bearer abc.DEF-123"\n' "$h" > "$T/leak"; chmod +x "$T/leak"
RESULTS_PUT="$T/leak" bash "$PUT" "$T/src" "$T/dest/" > "$T/log" 2>&1
check "other user's home masked" "$(grep -c '/Users/<user>/x' "$T/log")" 1
check "bearer token masked" "$(grep -c 'Bearer <redacted>$' "$T/log") $(grep -c 'abc.DEF-123' "$T/log")" "1 0"
if [ "${#h}" -ge 3 ]; then check "host name masked" "$(grep -c ' on <host> with' "$T/log")" 1; fi

# Callers: compat-matrix.sh and live-proof.sh --results-dest copy through this script. Both
# stop early here (no npm for the matrix's beta host; no token for live-proof) and still copy.
mkdir -p "$T/nonpm"; printf '#!/bin/sh\nexit 1\n' > "$T/nonpm/npm"; chmod +x "$T/nonpm/npm"
printf '#!/bin/sh\necho "caller put $(basename "$1")"; mkdir -p "$2" && cp -R "$1" "$2"\n' > "$T/cput"; chmod +x "$T/cput"
rm -rf "$T/cdest"
env PATH="$T/nonpm:$PATH" WORK_ROOT="$T/cw" RESULTS_PUT="$T/cput" \
  bash "$HERE/compat-matrix.sh" --hosts beta --results-dest "$T/cdest" > "$T/log" 2>&1
check "compat-matrix: copy logged" "$(grep -c '^results-put: caller put hs-compat-' "$T/log")" 1
check "compat-matrix: final rc line" "$(grep -c '^results-put: rc=0 after 1 of 3 tries$' "$T/log")" 1
check "compat-matrix: run copied" "$(find "$T/cdest" -maxdepth 1 -name 'hs-compat-*' | wc -l | tr -d ' ')" 1
check "compat-matrix: local run deleted" "$(find "$T/cw" -maxdepth 1 -name 'hs-compat-[0-9]*' | wc -l | tr -d ' ')" 0
rm -rf "$T/cdest"
env WORK_ROOT="$T/lw" RESULTS_PUT="$T/cput" \
  bash "$HERE/live-proof.sh" --results-root "$T/lr" --results-dest "$T/cdest" > "$T/log" 2>&1
check "live-proof: copy logged" "$(grep -c '^results-put: caller put ' "$T/log")" 1
check "live-proof: final rc line" "$(grep -c '^results-put: rc=0 after 1 of 3 tries$' "$T/log")" 1
check "live-proof: results copied" "$(find "$T/cdest" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" 1
check "live-proof: local results deleted" "$(find "$T/lr" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" 0

echo "results-put tests: $([ "$fails" = 0 ] && echo PASS || echo "FAIL ($fails)")"
[ "$fails" = 0 ]
