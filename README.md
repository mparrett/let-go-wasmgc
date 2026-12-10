<p align="center">
<img src="docs/logo.png" alt="A blue lambda gopher with dragon horns and wings" width="160" />
</p>

# let-go-wasmgc

Compile [let-go](https://github.com/nooga/let-go) programs to small
WebAssembly modules that run in the browser. let-go is a Clojure dialect
written in Go; this project is an experimental compiler for it, separate
from let-go itself.

**Try it in your browser:** https://matt.parrett.us/let-go-wasmgc/ has a
REPL, an editor (legmacs), a roguelike (xsofy), and the compiler itself
compiling your code in the page. No server is involved. The pages need
WebAssembly JSPI: as of 2026-10-03 that is Chrome or Edge 137 or newer on
desktop, with Safari 27 shipping it and Firefox planning it for 153.

## Two targets

- **WasmGC** (the default): a program becomes one WebAssembly module with
  the let-go runtime it needs compiled in, and no bytecode VM inside. The
  xsofy game is 115 KB over the wire (brotli, as of 2026-10-20).
- **LLVM** (`--target llvm`): the same programs compiled to native
  binaries, for desktops and for small 32-bit and bare-metal boards.

Both start from let-go's own optimizer, and every result is checked against
native `lg`, so a difference shows up as a failing check rather than a
surprise.

## Status

Experimental, and already running real programs:

- xsofy and legmacs run as WasmGC modules (in the browser and under node)
  and as native binaries.
- On WasmGC, 186 of the 241 files in jank's shared Clojure test suite pass
  (as of 2026-12-08); a pull request may not lower that count. The LLVM
  target's count is not measured yet.
- Not supported yet: arithmetic on BigDecimal, `go` blocks and channels,
  `defmulti`, and interop from the evaluator. On the LLVM target, BigInt
  and Ratio are not values yet either.

[docs/STATUS.md](docs/STATUS.md) has the details, module sizes and every
named limit; [docs/ROADMAP.md](docs/ROADMAP.md) lists what comes next.

## Try it locally

Clone this repository beside checkouts of let-go and legmacs, build lg at
the pinned let-go commit, and install the tools listed in
[CONTRIBUTING.md](CONTRIBUTING.md#setup). Then run legmacs on WasmGC under
node (`C-x C-e` evaluates, `C-x C-c` quits):

```sh
mkdir -p /tmp/lw-play
host/build-legmacs-module.sh /tmp/lw-play/legmacs.wasm
node host/node-host.mjs /tmp/lw-play/legmacs.wasm
```

or as a native binary through the LLVM target (about two minutes to
compile):

```sh
LG_ARGS="-source-paths ../legmacs" checks/native-run.sh ../legmacs/main.lg
```

## Documentation

- [CONTRIBUTING.md](CONTRIBUTING.md): setup, quick starts, the checks a
  change runs, and how the repository is published.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): a map of the code, and
  [docs/READING-GUIDE.md](docs/READING-GUIDE.md) a guided walk through it.
- [DECISIONS.md](DECISIONS.md): the design record.
- [FINDINGS.md](FINDINGS.md): native let-go behaviours met along the way.

Issues and pull requests are welcome.

## How this is built

Much of the code and documentation here is written with AI coding tools,
directed and reviewed by the maintainers. The logo was adapted from
let-go's mascot.

## License

MIT; see [LICENSE](LICENSE). [NOTICE](NOTICE) lists the material taken from
let-go, xsofy and legmacs.
