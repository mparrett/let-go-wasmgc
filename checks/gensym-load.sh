#!/usr/bin/env bash
# checks/gensym-load.sh — P9.1 (D196, the D188/D192 rule). Loading the driver
# must not change how many gensyms are taken before a program's macros expand.
# Destructuring (one per binding) and `for` (four) in src/ take gensyms when
# the file loads; #() does not on the pinned lg (it reads as (fn* [%1] ..)).
# The counter carries into the program's expansions and renumbers locals in
# every emitted module (D174, D188, the PR #1 legmacs byte shift in D192)
# without changing behaviour. The 20 small programs of the GC byte guard can
# miss that; this row catches it in a few seconds.
#
# Compiles checks/fixtures/gensym-probe.lg with --no-rt (load-time effects
# only; no runtime library built) and compares the counter its macro saw with
# EXPECT. A src/ change that moves it either leaves the count alone by avoiding
# the gensym, or records the new value here and says in its DECISIONS entry
# that local numbering moved (checked with "differs only in local numbering"
# plus gate 1).
# Inputs: src/, rt/ (--no-rt skips building the runtime library but the loader
# still reads rt/wasm/*.lg in README order before the probe expands, so a
# destructuring defn added to the runtime moves the count too), the fixture,
# checks/env.sh. The probe runs under the default loading configuration:
# LW_RUNTIME_COMPILE, LW_EXPORT_RT and LW_RT_DIR are cleared, since the
# self-host rows (D193) load two more files and take 22 more gensyms, and a
# caller exporting them must not read as a src/ regression.
#
# Then writes lw-rt's D209 snapshot from the same sources: the writer checks
# that its text reads back equal, so a runtime form that does not survive
# print and read (2026-10-10: an infinity literal, printed +Inf/-Inf and read
# as a symbol) fails here in a second instead of in the P12 rows' builds.
set -uo pipefail
. "$(dirname "$0")/env.sh"
cd "$(dirname "$0")/.."
EXPECT=1165   # 1130 at let-go ff1e6dac, 1133 at e9789b7d (D217); lw_rt's deftype registry and rewrite take one (D230); the dbccbf0f lg takes 28 more at load, the da4e1b01 lg 3 more
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
env -u LW_RUNTIME_COMPILE -u LW_EXPORT_RT -u LW_RT_DIR \
  "$LG" -source-paths "$PWD/src" src/driver.lg --no-rt checks/fixtures/gensym-probe.lg "$t/p.wat" >"$t/log" 2>&1 \
  || { echo "compile failed"; tail -5 "$t/log"; exit 1; }
# the string's data segment is named after its hex bytes: s_<hex of "lw-gensym-probe-">...
hex=$(grep -o 's_6c772d67656e73796d2d70726f62652d[0-9a-f]*' "$t/p.wat" | head -1)
[ -n "$hex" ] || { echo "probe string not found in the module"; exit 1; }
got=$(printf '%s' "${hex#s_6c772d67656e73796d2d70726f62652d}" | sed 's/../\\x&/g')
got=$(printf "$got")
env -u LW_RUNTIME_COMPILE -u LW_EXPORT_RT -u LW_RT_DIR -u LW_HOST_FS -u LW_HOST_ASM \
  LW_RT_SNAPSHOT_WRITE="$t/snap.edn" "$LG" -source-paths "$PWD/src" -e "(require 'lw-rt)" >"$t/snap.log" 2>&1 \
  || { echo "snapshot write failed (a runtime form does not read back equal?):"; grep -v '^\s*at ' "$t/snap.log" | grep -v WARNING | head -4; exit 1; }
if [ "$got" = "$EXPECT" ]; then
  echo "OK gensym counter after load: $got; snapshot writes and reads back ($(wc -c <"$t/snap.edn" | tr -d ' ') bytes)"
else
  echo "MOVED gensym counter after load: $got (recorded $EXPECT)"
  echo "a src/ or rt/ change takes a different number of gensyms at load; see the header"
  exit 1
fi
