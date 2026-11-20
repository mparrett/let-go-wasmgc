#!/usr/bin/env bash
# The match relation for every differential check in this plan.
#
#   checks/oracle.sh <program.lg> [args...]
#
# Runs the program under native lg and under the wasm backend, and declares
# a MATCH only when all three agree:
#   1. stdout, byte for byte;
#   2. exit class: both 0, or both non-zero;
#   3. on non-zero exit, the first line of stderr after normalisation
#      (paths, addresses and "at <file>:<line>" suffixes stripped), so a
#      program that throws must throw the same error, not merely fail.
# Prints MATCH or MISMATCH <which> and exits 0/1, or NOT BUILT / NOT
# IMPLEMENTED and exits 3 when either side can't run (a missing native lg, or
# a 127 "command not found" from either side). Nothing else counts as
# "matches" anywhere in the plan.
#
# Env: LG (native lg; default = the plan's pinned main build), LG_ARGS (args before the program),
#      WASM_RUN (command that compiles+runs an .lg through the backend and
#      behaves like lg on stdout/stderr/exit; unset = NOT IMPLEMENTED, exit 3),
#      KEEP=1 to leave the scratch dir behind,
#      LW_ORACLE_NATIVE=<prefix>: native lg's run of this same program and
#      args, already made (<prefix>.out, .err, .rc), used instead of running
#      it again (checks/run-corpus.sh, which ran it to check a .expected).
set -uo pipefail
. "$(dirname "$0")/env.sh"
prog=$1; shift
[ -n "${WASM_RUN:-}" ] || { echo "NOT IMPLEMENTED: WASM_RUN unset (backend runner missing)"; exit 3; }
[ -x "$LG" ] || { echo "NOT BUILT: native lg missing: $LG"; exit 3; }
t=$(mktemp -d); trap '[ -n "${KEEP:-}" ] || rm -rf "$t"' EXIT
# Native macro contexts include a process address; emitted diagnostics keep
# the function name alone. Ignore that token in this compiler context only.
norm() { sed -E -e 's/\x1b\[[0-9;]*m//g' -e 's#(/[^ :]+)+/##g' -e 's/0x[0-9a-f]+/0xADDR/g' -e 's/(Executing macro .* \(<(fn|mfn|native-fn)( .*)?) 0xADDR(>\) failed)/\1\4/g' -e 's/ at [^ ]+:[0-9]+//g' -e 's/:[0-9]+:[0-9]+$//' | grep -m1 -i 'error' ; }
# LG_ARGS: extra native-lg args before the program (e.g. -source-paths <root>); split on whitespace by design.
# limit.sh: run-corpus.sh's per-program limits; a no-op for any other caller
if [ -n "${LW_ORACLE_NATIVE:-}" ]; then
  cp "$LW_ORACLE_NATIVE.out" "$t/n.out"; cp "$LW_ORACLE_NATIVE.err" "$t/n.err"; nx=$(cat "$LW_ORACLE_NATIVE.rc")
else
  "$(dirname "$0")/limit.sh" run "$LG" ${LG_ARGS:-} "$prog" "$@" >"$t/n.out" 2>"$t/n.err"; nx=$?
fi
$WASM_RUN "$prog" "$@" >"$t/w.out" 2>"$t/w.err"; wx=$?
# 127 is the shell's "command not found": a side that never started. Two of
# them agree on empty output and exit class, so without this they were a MATCH.
if [ $nx -eq 127 ] || [ $wx -eq 127 ]; then
  echo "NOT BUILT: a side did not start (native $nx, backend $wx)"
  head -3 "$t/n.err" "$t/w.err"; exit 3
fi
if [ "$((nx==0))" != "$((wx==0))" ]; then echo "MISMATCH exit ($nx vs $wx)"; exit 1; fi
if [ $nx -eq 0 ]; then
  if ! cmp -s "$t/n.out" "$t/w.out"; then echo "MISMATCH stdout"; diff "$t/n.out" "$t/w.out" | head -5; exit 1; fi
else
  # lg prints its error report to STDOUT with ANSI colour, file:line:col and a
  # source excerpt; compare the normalised first error line of all output.
  ne=$(cat "$t/n.out" "$t/n.err" | norm); we=$(cat "$t/w.out" "$t/w.err" | norm)
  if [ "$ne" != "$we" ]; then echo "MISMATCH error"; echo "  native: $ne"; echo "  wasm:   $we"; exit 1; fi
fi
echo MATCH
