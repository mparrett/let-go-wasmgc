# P6.5: legmacs size and boot (measured 2026-12-06, checks/size-boot.sh --legmacs)

legmacs 187fea2 `main.lg`, lg da4e1b01 (`lg-da4e1b0162`), headless Chromium via `checks/browser-boot.mjs --legmacs-time`, 5 runs per lane, medians.
Times taken at load average 4 to 8; they do not compare with earlier captures taken on a quieter machine (170 ms on
2026-11-19). A back-to-back run of the module before and after the pin move gave 494 and 498 ms, so the pin is not the cause.
Bundle = every file the page fetches except xterm.js + addon-fit, which both pages load from cdn.jsdelivr.net. Times are
from navigation: boot = first text in xterm, first frame = the *scratch* mode line on screen.

| lane | bundle raw | brotli -q 11 | gzip -9 | boot | first frame |
|---|---|---|---|---|---|
| lower-wasm (emitted) | 734 KB | 185 KB | 223 KB | 491 ms | 491 ms |
| stock Go (lg -w, let-go da4e1b01) | 9.29 MB | 6.77 MB | 6.87 MB | does not boot | does not boot |

lower-wasm module alone: 2,312,326 B as emitted, 705,093 B after `wasm-opt -O3` (served), 175,273 B brotli, 211,502 B gzip.
Runs (ms) lower-wasm: boot [583, 476, 491, 477, 498], first frame [583, 476, 491, 477, 498].
stock boot: run 0: program ended before the first frame: error: getwd: not implemented on js --> main.lg:85:35 stack trace: at cwd (main.lg:85:35) at load-file-or-scratch (main.lg:156:45) at build-workspace (main.lg:168:19) at main (main.lg:179:27) 

The stock lane builds but does not boot legmacs: under js/wasm let-go's `os/cwd` raises "getwd: not implemented on js",
and main.lg calls it to set up the *scratch* buffer, so its boot column is empty and the comparison is bundle size only.
The lower-wasm runtime returns "" for `os/cwd` (D138: no file system in the module).
