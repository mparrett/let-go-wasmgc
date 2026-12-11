# checks/env.sh — sourced by every script here. One root, LW_ROOT, holds the
# sibling checkouts and the pinned lg:
#   $LW_ROOT/let-go      let-go checkout containing commit 659bf1c0
#   $LW_ROOT/xsofy       xsofy checkout (its corpora and the browser lane)
#   $LW_ROOT/legmacs     legmacs checkout
#   $LW_ROOT/lg-bin/lg-659bf1c000   native lg built from that commit
# LW_ROOT is found automatically when this repository sits beside let-go/
# (a plain clone next to its siblings) or three levels below it (inside a
# workspace); otherwise set it. Each path can still be overridden on its own
# (LG, LETGO, XSOFY, LEGMACS, WASM_OPT, WASM_MERGE). Exported so the driver
# (lw_rt.lg reads LETGO) and the row commands in items.tsv see the same values.
# Works when sourced from bash (the scripts) and from an interactive zsh.
if [ -n "${BASH_SOURCE:-}" ]; then lw_env_src=${BASH_SOURCE[0]}; else eval 'lw_env_src=${(%):-%x}'; fi
lw_env_here=$(cd "$(dirname "$lw_env_src")/.." && pwd)
if [ -z "${LW_ROOT:-}" ]; then
  # a root must hold both let-go/ and lg-bin/: a workspace that only symlinks
  # let-go/ beside this tree is not it.
  for lw_c in "$lw_env_here/.." "$lw_env_here/../../.."; do
    if [ -d "$lw_c/let-go" ] && [ -d "$lw_c/lg-bin" ]; then LW_ROOT=$(cd "$lw_c" && pwd); break; fi
  done
fi
: "${LW_ROOT:?set LW_ROOT to the directory holding let-go/, xsofy/, legmacs/ and lg-bin/ (see checks/env.sh)}"
LG=${LG:-$LW_ROOT/lg-bin/lg-659bf1c000}
LETGO=${LETGO:-$LW_ROOT/let-go}
XSOFY=${XSOFY:-$LW_ROOT/xsofy}
LEGMACS=${LEGMACS:-$LW_ROOT/legmacs}
# binaryen: the Homebrew install when present, else whatever is on PATH.
# Override with WASM_OPT / WASM_MERGE.
lw_brew=/opt/homebrew/opt/binaryen/bin
WASM_OPT=${WASM_OPT:-$( [ -x "$lw_brew/wasm-opt" ] && echo "$lw_brew/wasm-opt" || command -v wasm-opt || echo wasm-opt)}
WASM_MERGE=${WASM_MERGE:-$( [ -x "$lw_brew/wasm-merge" ] && echo "$lw_brew/wasm-merge" || command -v wasm-merge || echo wasm-merge)}
# One slot pool for every agent and session (checks/sem.sh); not under $TMPDIR,
# which differs per session and gave each agent its own set of slots.
LW_SEM=${LW_SEM:-/tmp/lw-sem-$(id -u)}
# Each issue's workflow state (checks/state.sh): the local journal, which is
# the store, and its caches. Durable, outside the tree and outside /tmp.
LW_STATE=${LW_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/let-go-wasmgc}
# This machine's own settings, untracked (for one, LW_SLOTS=1 while memory is
# tight): sourced last, so they override the defaults above.
[ -f "$LW_STATE/local.sh" ] && . "$LW_STATE/local.sh"
# The slot pool's size (checks/sem.sh): one slot per 8 GB of physical memory,
# from 1 to 4, unless set above. sem.sh and slots.sh both read this number.
if [ -z "${LW_SLOTS:-}" ]; then
  lw_mem=$(sysctl -n hw.memsize 2>/dev/null || awk '/^MemTotal:/ {print $2 * 1024}' /proc/meminfo 2>/dev/null)
  LW_SLOTS=$(( ${lw_mem:-0} / 8589934592 )); [ "$LW_SLOTS" -lt 1 ] && LW_SLOTS=1; [ "$LW_SLOTS" -gt 4 ] && LW_SLOTS=4
fi
export LW_ROOT LG LETGO XSOFY LEGMACS WASM_OPT WASM_MERGE LW_SEM LW_STATE LW_SLOTS
unset lw_env_here lw_env_src lw_c lw_brew lw_mem
