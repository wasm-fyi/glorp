# Corpus verification

The macOS arm64 run verified the checked-in modules with V8 **16.2.67**, Wasmtime **46.0.1** (`823d1b8f2`), and wasm-tools **1.260.0**. The [machine-readable report](verification-report.json) records exact tool version strings, tier totals, metadata-declared compiler versions, and a digest over the sorted passing workload IDs, artifact hashes and checksums. The [toolchain inventory](docs/TOOLCHAINS.md) pins the added producers and their build dependencies. Historical compiler declarations are preserved as recorded, including entries that have no exact version.

| Tier | Required validator | Required rejection | Passed | Failed |
|---|---|---|---:|---:|
| V1 | Wasm 1.0 | — | 1,512 | 0 |
| V2 | Wasm 2.0 | Wasm 1.0 | 1,151 | 0 |
| V3 | Wasm 3.0 | Wasm 2.0 | 1,569 | 0 |
| **Total** | | | **4,232** | **0** |

The verifier checks that the original artifact is core Wasm and has zero imports. It invokes each benchmark twice in one instance per engine and compares the unsigned bit pattern of the returned `i32` or `i64` against both engines and the declared checksum. It renames WASI lifecycle exports on a temporary copy where necessary to keep Wasmtime's linker from treating a benchmark as a command. A Wasm start section still runs once per instance.

The [CI workflow](.github/workflows/verify.yml) runs the independent reference models, the full corpus check, and the memory probe on the added suites with pinned macOS arm64 engine archives. It checks each tier in a separate job. The first Linux x86-64 run found eight matching dual-oracle results that differed from the recorded checksums and seven oracle process failures, all in legacy workloads. The checked-in checksums therefore use macOS arm64 as their CI reference platform. The opcode audit counts actual instructions from disassembly, including constant expressions where applicable. Full tier coverage is 171/171, 435/435 and 495/495. Across the three tiers, the audit found 10,864 distinct static opcode pairs within function bodies.

```sh
atock -t test -d "glorp: full dual-oracle verification" -- \
  node scripts/verify.mjs --all -j 12 --report

atock -t test -d "glorp: new workload memory stability" -- \
  node scripts/verify.mjs v{1,2,3}/workloads/cross-compiler \
    v{1,2,3}/workloads/compiler-stress v1/workloads/ecs \
    -j 12 --memory-stability --report=memory-report.json
```

The initial expansion passed the memory probe on all 143 added workloads. The first language-balance batch passed on its 49 workloads using the pinned engines. The next three batches passed on 259, 373 and 408 additions using the same engines. Separate-checkout rebuilds reproduced the added Wasm binaries byte-for-byte. The manifest audit matched the artifact hashes of all 3,824 workloads present before the latest batch.

The memory probe adds observable exports to a temporary copy for every linear memory, including unexported and memory64 memories. After four warm-up calls, it checks the checksum on 16 more calls and compares each memory's page count before and after that window in both engines. This detects continued page growth during the observation window. Heap reuse within a fixed page count and WasmGC heap consumption are outside the measurement.
