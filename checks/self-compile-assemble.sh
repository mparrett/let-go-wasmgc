#!/usr/bin/env bash
# checks/self-compile-assemble.sh — row P12.4: the host-import assembly seam
# (D206, D211). The backend carried as a program (checks/self-compile.sh's
# renamed copy of src/, here with driver.lg as lwx.driver) compiles
# corpus/scalar/ref.lg INSIDE the module through driver/compile-text and hands
# the text to env.assemble; src/run.mjs parses it with wasm-tools, writes the
# binary to LW_ASSEMBLE_OUT and the text beside it (<out>.wat).
#
# Oracle, for each fixture: wasm-tools parse of that saved text gives the
# saved binary byte for byte, and the carried compiler's text equals the
# native driver's for the same program and options (`driver.lg --no-rtlib`,
# same LW_* settings), run as the renamed copy the module carries, since
# the backend's own namespaces name some of the functions it emits. The
# fixtures are ref.lg, os-args.lg, fib.clj, with-out-str.lg, string-twins.lg,
# long.lg, regex.lg and cycle.lg
# (git-issue:9e3d609: os-args.lg reaches let-go.lang.bignum, where typeinfer
# reads var names, and ref.lg alone missed a difference there; git-issue:006904d:
# with-out-str.lg reaches lw-ext's intrinsics through the program table,
# string-twins.lg natives whose twin is found by value, long.lg a twin whose
# body names a var core refers from let-go.types, regex.lg regex literals,
# which are constants built from lw-ext's stand-ins, and cycle.lg a core fn
# as a value whose -seq helper is private).
# MATCH, exit 0, iff every fixture passes both.
#
# Builds as self-compile.sh does (LW_HOST_FS=1, the D209 snapshot written
# from the copy and restored in the module only, LW_LETGO_CORE and let-go's
# ir/ from the pinned commit, a persistent rtlib cache) plus LW_HOST_ASM=1,
# which is a term of the rtlib key and of the snapshot's flags, so the first
# run builds its own runtime library cold. --no-rtlib for ref.lg: the rtlib
# key hashes the lg binary through os/sh, which the module cannot run, so a
# carried compile would miss the cache and its rebuild would need spit.
# LW_SC_FIXTURES overrides the list (space-separated paths).
#
# Prints the fixture's lines (the compile's "Elapsed time", the text's length
# and hex32, the binary's length), the module size and the build and run
# times. Env: LG, LETGO (env.sh), LW_SELF_COMPILE_CACHE (the rtlib dir), KEEP=1.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/checks/env.sh"
export LG
prog=$root/checks/fixtures/self-compile-assemble/main.lg
fixtures="${LW_SC_FIXTURES:-$root/corpus/scalar/ref.lg $root/corpus/scalar/os-args.lg $root/corpus/scalar/fib.clj $root/checks/fixtures/self-compile-assemble/with-out-str.lg $root/checks/fixtures/self-compile-assemble/string-twins.lg $root/checks/fixtures/self-compile-assemble/long.lg $root/checks/fixtures/self-compile-assemble/regex.lg $root/checks/fixtures/self-compile-assemble/cycle.lg}"
t=$(mktemp -d); trap '[ -n "${KEEP:-}" ] && echo "kept $t" >&2 || rm -rf "$t"' EXIT
# the module build is shared with self-compiled-run.sh (P12.5)
. "$root/checks/self-compile-module.sh"
sc_setup || exit 1
sc_build "$prog" || { echo "MISMATCH self-compile-assemble: the module did not build"; exit 1; }
echo "module built (${size} bytes; ${build}s)"
fail=0
for ref in $fixtures; do
  b=$(basename "$ref")
  # the renamed copy, run natively: the module's own names (lwx.lw-ext/double-v)
  # are part of the text it emits
  # (lwx.driver does not start a compile on load, so -main is called here)
  # a multi-namespace fixture's libraries sit in a lib/ beside it (as P7.11's
  # corpus/eval/program/multi/lib); both compiles get it as a source path
  sp=; [ -d "$(dirname "$ref")/lib" ] && sp=$(cd "$(dirname "$ref")/lib" && pwd)
  if ! "$LG" -source-paths "$lib${sp:+:$sp}" -e "(require 'lwx.driver) (lwx.driver/-main \"--no-rtlib\" ${sp:+\"-source-paths\" \"$sp\" }\"$ref\" \"$t/$b.native.wat\")" >"$t/$b.native.log" 2>&1 ||
     [ ! -s "$t/$b.native.wat" ]; then
    echo "MISMATCH $b: the native compile failed:"; tail -5 "$t/$b.native.log"; fail=1; continue
  fi
  start=$(date +%s)
  LW_RT_SNAPSHOT=$t/rt-snapshot.edn LW_ASSEMBLE_IN=$ref LW_ASSEMBLE_SP=$sp LW_ASSEMBLE_OUT=$t/$b.wasm \
    node "$root/src/run.mjs" "$t/m.wasm" "$prog" >"$t/$b.module.txt" 2>"$t/$b.module.err"
  rc=$?
  run=$(( $(date +%s) - start ))
  sed "s/^/  $b module: /" "$t/$b.module.txt"
  if [ $rc -ne 0 ]; then
    echo "MISMATCH $b: the module exited $rc (${run}s):"
    grep -v '^\s*at ' "$t/$b.module.err" | grep -v '^\s*$' | head -8; fail=1; continue
  fi
  if [ ! -f "$t/$b.wasm" ] || [ ! -f "$t/$b.wasm.wat" ]; then
    echo "MISMATCH $b: the host kept no binary or text"; fail=1; continue
  fi
  if ! cmp -s "$t/$b.wasm.wat" "$t/$b.native.wat"; then
    echo "MISMATCH $b: the carried WAT differs from native's:"
    diff "$t/$b.native.wat" "$t/$b.wasm.wat" | head -12; fail=1; continue
  fi
  if ! wasm-tools parse "$t/$b.wasm.wat" -o "$t/$b.oracle.wasm"; then
    echo "MISMATCH $b: wasm-tools cannot parse the saved text"; fail=1; continue
  fi
  bin=$(wc -c <"$t/$b.wasm" | tr -d ' ')
  if cmp -s "$t/$b.wasm" "$t/$b.oracle.wasm" && grep -qx "binary $bin" "$t/$b.module.txt"; then
    echo "ok $b: carried WAT is native's ($(wc -c <"$t/$b.native.wat" | tr -d ' ') bytes), binary ${bin} bytes = wasm-tools' (run ${run}s)"
  else
    echo "MISMATCH $b: the kept binary ($bin bytes) is not wasm-tools' for the same text ($(wc -c <"$t/$b.oracle.wasm" | tr -d ' ') bytes) or the module saw another length"; fail=1
  fi
done
if [ $fail -eq 0 ]; then
  echo "MATCH self-compile-assemble ($(echo $fixtures | wc -w | tr -d ' ') fixtures; module ${size} bytes; build ${build}s)"
else
  exit 1
fi
