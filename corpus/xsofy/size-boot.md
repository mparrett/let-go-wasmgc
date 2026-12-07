# P4.3: lane 5 size and boot (measured 2026-12-06, checks/size-boot.sh)

xsofy 45de549, lg da4e1b01 (`lg-da4e1b0162`), headless Chromium via checks/boot-time-probe.mjs, 5 runs per lane, medians.
Times taken at load average 4 to 8; they do not compare with earlier captures taken on a quieter machine.
Bundle = every file the page fetches (shell included in both). Boot times are from navigation; the title card itself
animates for part of the time-to-title on every lane.

| lane | bundle raw | brotli -q 11 | gzip -9 | time-to-title | time-to-map |
|---|---|---|---|---|---|
| lane 5: lower-wasm (emitted) | 544 KB | 153 KB | 181 KB | 4841 ms | 5909 ms |
| stock Go (lg -w, let-go da4e1b01) | 9.39 MB | 6.82 MB | 6.92 MB | 4996 ms | 6664 ms |
| TinyGo (recorded 2026-09-20, not re-run) | 2.3 MB | 1.27 MB (floor build) | 1.70 MB (floor build) | 8725 ms | 12553 ms |

Lane 5 module alone: 1,952,922 B as emitted, 445,202 B after `wasm-opt -O3` (served), 118,588 B brotli, 140,794 B gzip.
Runs (ms): lane 5 title [4841, 4825, 4776, 4861, 4891], map [5909, 5909, 5860, 5945, 5974]; stock title [5034, 5058, 4964, 4996, 4995], map [6667, 6692, 6663, 6664, 6662].
TinyGo row: memory `letgo-aot-tinygo-xsofy-lanes` (xsofy 0e2a8b8 × let-go 36b13f79, another day and load); its 2.3 MB is
the raw bundle, its compressed figures are the 2026-09-20 footprint audit's floor build (wasm-opt -Oz, external wasm).
