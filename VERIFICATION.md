# Corpus verification

The macOS arm64 verification used V8 **16.2.67**, Wasmtime **46.0.1** (`823d1b8f2`), and wasm-tools **1.260.0**. The [machine-readable report](verification-report.json) binds the full sweep and the correction rechecks to the checked-in binaries. It records exact tool version strings, tier totals, metadata-declared compiler versions, and a digest over the sorted passing workload IDs, artifact hashes and checksums. The [toolchain inventory](docs/TOOLCHAINS.md) pins the added producers and their build dependencies. Historical compiler declarations are preserved as recorded, including entries that have no exact version.

| Tier | Required validator | Required rejection | Passed | Failed |
|---|---|---|---:|---:|
| V1 | Wasm 1.0 | — | 5,050 | 0 |
| V2 | Wasm 2.0 | Wasm 1.0 | 4,892 | 0 |
| V3 | Wasm 3.0 | Wasm 2.0 | 4,761 | 0 |
| **Total** | | | **14,703** | **0** |

The verifier checks that the original artifact is core Wasm and has zero imports. It invokes each benchmark twice in one instance per engine and compares the unsigned bit pattern of the returned `i32` or `i64` against both engines and the declared checksum. It renames WASI lifecycle exports on a temporary copy where necessary to keep Wasmtime's linker from treating a benchmark as a command. A Wasm start section still runs once per instance.

The Wasm 1.0 and memory64 Blasius workloads now bracket the Falkner–Skan roots and check for non-finite results before hashing. Both revisions return `12374236868859405347` on macOS ARM64 and Linux x86-64. Eight other workloads now use explicit masks for partial-lane selection, unsigned seven-bit dot operands with signed accumulation where needed, and explicitly rounded floating-point operations in the rasterizer. The [published correction receipt](published-corrections.json) records the exact changed files, byte-identical clean rebuilds, and repeated checksum and memory checks on both platforms.

Linux x86-64 verified 13,026 current artifacts in the full sweep and eight corrected artifacts in a follow-up. The receipt binds both sets to the current manifest and checks that their union covers all 13,034 workloads. A separate Linux run passed all 481 workloads tagged Relaxed SIMD with Wasmtime's deterministic profile.

Pass `--deterministic-profile` to compare ordinary V8 against Wasmtime with NaN canonicalization and host-independent relaxed SIMD enabled. This catches checksums that depend on those engine choices when the engines take different paths. The correction receipt records this check across all three tiers using macOS ARM64 for Wasm 1.0 and 2.0 and Linux x86-64 for Wasm 3.0.

The [CI workflow](.github/workflows/verify.yml) runs the independent reference models, the full corpus check, and the memory probe on the added suites with pinned macOS arm64 engine archives. It checks each tier in a separate job and distributes each tier’s memory probe across four producer-balanced jobs. The memory shards allow up to 300 seconds per engine. When every failure in a shard is an engine timeout, CI retries those workload paths serially with a 600-second limit and uploads both reports. The existing Grain Pareto selection port timed out in hosted CI and passed the local serial retry on the identical artifact. The first hosted run at parity timed out on the Grain radar probe at the 180-second limit. The optimized port preserves the original fixture and checksum. The first Linux x86-64 run found eight matching dual-oracle results that differed from the recorded checksums and seven oracle process failures, all in legacy workloads. The checked-in checksums therefore use macOS arm64 as their CI reference platform. The opcode audit counts actual instructions from disassembly, including constant expressions where applicable. Full tier coverage is 171/171, 435/435 and 495/495. The [coverage report](coverage-report.json) records the static opcode pairs within function bodies, their module counts, and structural metrics.

```sh
atock -t test -d "glorp: full dual-oracle verification" -- \
  node scripts/verify.mjs --all -j 12 --report

mkdir -p build
node scripts/tier-expansion-inventory.mjs \
  --baseline 0531a072b7e30bca6a6c034e005cfead71f88bcd --no-tier-cap > build/expansion-inventory.json
node -e 'for (const tier of Object.values(require("./build/expansion-inventory.json").tiers)) for (const item of tier.newWorkloads) console.log(item.directory)' > build/expansion-targets.txt
atock -t test -d "glorp: new workload memory stability" -- \
  env GLORP_ORACLE_TIMEOUT_MS=300000 node scripts/verify.mjs \
    --targets-file build/expansion-targets.txt -j 6 --memory-stability --report=memory-report.json
```

The initial expansion and the two balance batches before the parity goal passed the memory probe. All 1,115 parity additions also passed the memory probe with the pinned engines and rebuilt byte-for-byte in separate checkouts. The final manifest audit matched the artifact hashes of all 3,451 workloads present before the goal.

The [memory-stability report](memory-stability-report.json) records all 5,808 additions and their checkpoint evidence. Two Grain projects timed out under concurrent builds and passed serial retry on identical artifacts. The [rebuild report](expansion-rebuild-report.json) records 5,808 byte-identical clean builds. The manifest audit matched all 4,566 baseline entries against `a14d894a`, and the expansion inventory found no changes to baseline workload files.

The [producer expansion report](producer-expansion-report.json) records the same-instance memory probes and byte-identical clean rebuilds for all 2,660 additions from the stock Go, V, Scala.js, Swift, Free Pascal, GHC, Wasocaml, Hoot, J2Wasm and .NET AOT batches, plus 1,669 subsequent non-LLVM direct-backend additions (711 `js2` and `jz` workloads, and 958 standalone domain-diverse `Waspy`, `Zig self-hosted`, `Roc dev`, and `c4wa` workloads across 33 categories). Every added workload passed strict tier validation, lower-tier rejection, dual-oracle V8 + Wasmtime execution, `--memory-stability`, `--deterministic-profile`, and byte-identical clean rebuilds. Every manifest entry from the published 10,374-workload baseline matched. The Hoot floorplan port passed its second memory probe at the CI timeout on an identical artifact. An earlier full run hit a V8 timeout at 300 seconds on the published V reservoir spillway program. The identical artifact passed an isolated memory probe in both engines, and the full suite passed on rerun with a 600-second per-engine limit.

The [expansion inventory](scripts/tier-expansion-inventory.mjs) reports the new projects relative to the selected baseline. `node scripts/rebuild-expansion.mjs --baseline 0531a072b7e30bca6a6c034e005cfead71f88bcd -j 8` checks the new projects in fresh directories with the documented producer toolchains.

Run `node scripts/audit-producer-expansion.mjs` to check the published verifier report, coverage counts, manifests, and clean-rebuild and memory receipts against the corpus. The audit hashes the additions and corrected artifacts, binds each memory report to the matching artifacts and declared checksums, and checks baseline preservation against the published baseline and explicitly recorded correction hashes.

The memory probe adds observable exports to a temporary copy for every linear memory, including unexported and memory64 memories. After four warm-up calls, it checks the checksum on 16 more calls and compares each memory's page count before and after that window in both engines. This detects continued page growth during the observation window. Heap reuse within a fixed page count and WasmGC heap consumption are outside the measurement.
