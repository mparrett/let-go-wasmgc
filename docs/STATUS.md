# Status

What runs today, how big it is, and what is not supported yet. The
[README](../README.md) has the short version.

## What works

Counts as of 2026-10-20 unless dated otherwise.

- **xsofy** (a roguelike) is playable from the emitted module in the browser
  and in a terminal under node. Its world dumps for seeds 1 to 20 at 60 turns
  are byte-identical to native lg, and a scripted screen dump matches the
  stock build at seed 424242.
- **legmacs** (an Emacs-like editor) boots in the browser and under node.
  343 of its 373 deftests pass under the backend (as of 2026-11-12, #106),
  and 28 of its 30 eval tests pass with the in-module evaluator. Typing a
  `defn` into `*scratch*` and evaluating it with `C-x C-e` works.
- **let-go's own core tests**: 271 of the 273 selected deftests pass, with
  the two remaining ones skipped by name.
- **The jank clojure-test-suite** (241 files of core tests, run through
  `checks/jank-suite.sh` against native lg) passes 186 files (as of 2026-12-08) on the WasmGC
  lane; `corpus/jank/baseline-wasm.tsv` ratchets the count, so a pull request
  may not drop a file. Of the rest, 46 print something other than native lg,
  6 still stop on Ratio, BigInt or BigDecimal and 3 do not compile (`checks/jank-suite.sh` prints
  the table). The llvm lane's baseline, `corpus/jank/baseline.tsv`, records
  no passing file yet: its count has not been measured.
- **On the llvm target** (as of 2026-11-14), the same programs compile to
  native binaries. xsofy and legmacs run on it as interactive
  terminal programs (#106), and legmacs reaches the same 343 of 373
  deftests on both lanes.
- **A browser REPL page** (`host/repl.html`) runs a let-go REPL entirely in
  the module.

Module sizes after `wasm-opt -O3`, brotli-compressed, as of 2026-10-20:

| module | brotli |
|---|---|
| legmacs, with the evaluator | 172 KB |
| legmacs, `LW_NO_EVAL=1` | 121 KB |
| xsofy | 115 KB |
| REPL page module | 82 KB |

## What doesn't work yet

Named limits, as of 2026-12-07: arithmetic on a BigDecimal is a named error
(BigInt and Ratio are values with native arithmetic, D230 and D243, through
`rt/let-go/lang`); `go` blocks and channels are not
supported, and `future` runs its body at the call (D162); the evaluator has
no interop, `deftype`, `defprotocol` or `defmulti` (D160). A library
namespace (one under `-source-paths`, since 2026-10-07) and a program's own
namespace (since 2026-10-15) may define `deftype`, `defrecord` and
`defprotocol`: a field-less type is a keyword tag, a type with fields a
record struct carrying one (D234; `pr-str`, `dissoc`, `=`, `hash`, `keys`
and `type` of a defrecord instance follow native), a protocol method one
dispatching defn (D204); `extend-type`, `reify` and `defmulti` are not
seen. [FINDINGS.md](../FINDINGS.md) lists native
let-go behaviours we met along the way.

On the llvm target, as of 2026-12-10, BigInt, Ratio and BigDecimal are not
runtime values (D15, git-issue:de22e8e): `bigint`, `rationalize`, `bigdec`
and a `/` of two Ints that yields a Ratio raise a named error
(`rt/llvm/math.lg`).

