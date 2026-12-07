#!/usr/bin/env bash
# checks/oracle-cases.sh — cases for checks/oracle.sh, with stand-in native and
# backend runners so no lg build is needed. Exit 0 iff all pass.
#   checks/oracle-cases.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0

# A stand-in runner: prints $1 and exits $2, whatever program it is given.
runner() { printf '#!/bin/sh\nprintf "%%s\\n" %q\nexit %s\n' "$2" "$3" >"$t/$1"; chmod +x "$t/$1"; }
runner say-hi hi 0
runner say-ho ho 0
runner not-found "" 127
echo '(println "hi")' >"$t/prog.lg"

# case <name> <want exit> <must-print regex> <LG> <WASM_RUN>
case_() {
  local name=$1 want=$2 must=$3 out rc bad=""
  out=$(LW_ROOT=$t LG=$4 WASM_RUN=$5 "$here/oracle.sh" "$t/prog.lg" 2>&1); rc=$?
  [ "$rc" = "$want" ] || bad="exit $rc, want $want"
  grep -qE "$must" <<<"$out" || bad="$bad; missing /$must/"
  if [ -n "$bad" ]; then echo "FAIL $name: $bad"; sed 's/^/    /' <<<"$out"; fail=1; else echo "ok   $name"; fi
}

case_ agree 0 '^MATCH$' "$t/say-hi" "$t/say-hi"
case_ disagree 1 '^MISMATCH stdout' "$t/say-hi" "$t/say-ho"
# Both sides failing to start used to agree on empty output and exit class,
# which printed MATCH without comparing anything.
case_ native-missing 3 '^NOT BUILT' "$t/no-such-lg" "$t/say-hi"
case_ native-127 3 '^NOT BUILT' "$t/not-found" "$t/say-hi"
case_ backend-127 3 '^NOT BUILT' "$t/say-hi" "$t/not-found"
case_ both-127 3 '^NOT BUILT' "$t/not-found" "$t/not-found"

exit $fail
