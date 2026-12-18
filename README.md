# glorp

<p align="center">
  <a href="https://wasm.fyi">website</a> ·
  <a href="https://github.com/wasm-fyi/wasm.fyi">wasm.fyi</a> ·
  <a href="https://github.com/wasm-fyi/oscorp">oscorp</a> ·
  <a href="DESIGN.md">design</a> ·
  <a href="BLUEPRINT.md">blueprint</a> ·
  <a href="LICENSE">license</a> ·
  <a href="NOTICE">notice</a> ·
  <a href="https://github.com/sponsors/JairusSW">sponsor</a>
</p>

**glorp** — *A General purpose, Large set of cORPora for improving your wasm engines!*

A large-scale (~3,000 workloads), real-world WebAssembly benchmark and conformance corpus compatible with [wasm.fyi](https://wasm.fyi) schema 2, split across three strict WebAssembly specification tiers (`v1` Wasm 1.0 MVP, `v2` Wasm 2.0, and `v3` Wasm 3.0).

## Why glorp?

- **Three strict WebAssembly specification tiers.**
  - `v1/` (~1,000 workloads): Pure **Wasm 1.0 (MVP)** — strictly passes `wasm-tools validate --features=wasm1`.
  - `v2/` (~1,000 workloads): **Wasm 2.0** — actively exercises 128-bit SIMD, bulk memory, sign-extension, saturating float-to-int, multi-value, reference types, and mutable globals; passes `--features=wasm2` and strictly rejects under `--features=wasm1`.
  - `v3/` (~1,000 workloads): **Wasm 3.0** — actively exercises GC (`struct`/`array`/`i31`/subtyping/casts), typed function references, tail calls, exception handling (`try_table`/`exnref`), multi-memory, memory64, relaxed SIMD, extended-const, and branch hinting; passes `--features=wasm3` and strictly rejects under `--features=wasm2`.
- **100% spec instruction & edge-case coverage.** Audited continuously with `scripts/coverage-report.mjs` across every opcode and proposal in Wasm 1.0, 2.0, and 3.0.
- **Real-world complexity & wide size variety.** No synthetic spin-loops or toy microbenchmarks. Workloads span lightweight focused codecs/parsers/spec-corners up through absurdly complex, multi-file engines (databases, scripting VMs, CPU emulators, compilers, renderers, solvers, compression/crypto suites, ML/DSP pipelines).
- **Broad language & compiler diversity.** Built across C (`clang` LLVM 18/20/22), C++ (`clang++`), Rust (`rustc`/`cargo`), Zig (`zig` wasm32 & wasm64), AssemblyScript (`asc`/Binaryen), MoonBit (`moon` linear-memory & WasmGC), TinyGo (`tinygo`), Odin, C3, Nim, D (`ldc2`), and handcrafted WAT across varied optimization profiles (`-O2`, `-O3`, `-Os`, `-Oz`, LTO/non-LTO).
- **Standalone full-project folders.** Every workload lives in `v{1,2,3}/workloads/<category>/<name>/` as a self-contained project with native build files, source tree, `meta.json`, `justfile`, and reproducible `out.wasm`.
- **Dual-oracle determinism & idempotency.** Every binary has `abi: "core"` and `imports: "none"`, and is verified twice in a single instance against both **V8 (`d8`)** and **Wasmtime (`wasmtime`)** for bit-exact agreement on every checksum.

## Repository layout

```text
glorp/
  justfile                  # Root orchestrator (doctor, build, verify, manifest, coverage, clean)
  DESIGN.md                 # Architecture, dedup registry rules, toolchain matrix
  BLUEPRINT.md              # Master plan across all ~3,000 workloads
  workloads.jsonl           # Machine-readable dedup index
  LICENSE                   # MIT License
  NOTICE                    # Third-party attribution & credits
  scripts/
    toolchains.mjs          # Toolchain auto-detection & versions
    verify.mjs              # Strict tier validator + V8 & Wasmtime dual oracle (2x per instance)
    gen-manifest.mjs        # Generates wasm.fyi schema 2 manifest.json + catalog.json
    coverage-report.mjs     # Opcode, proposal, language, category, and size coverage audit
    build-all.mjs           # Parallel build/verify/clean runner
  v1/                       # Wasm 1.0 (MVP) corpus
    justfile
    manifest.json
    catalog.json
    workloads/<category>/<name>/
      justfile              # build, verify, clean, info
      meta.json             # wasm.fyi metadata + expected checksum
      <project files>       # Makefile / Cargo.toml / build.zig / moon.mod / go.mod / asconfig.json
      src/...               # Full source code
      out.wasm              # Reproducible compiled Wasm binary
  v2/                       # Wasm 2.0 corpus
  v3/                       # Wasm 3.0 corpus
  manifest.json             # Combined wasm.fyi schema 2 manifest
  catalog.json              # Combined wasm.fyi schema 2 catalog
```

## Quick commands

```sh
just doctor              # Check local compilers and reference engines
just build               # Build all workloads across v1, v2, v3
just build-tier v1       # Build a single tier
just verify              # Strictly validate + run V8 & Wasmtime dual oracle
just manifest            # Regenerate per-tier and combined manifest.json & catalog.json
just coverage --missing  # Audit opcode & proposal coverage and list any gaps
just clean               # Clean intermediate build artifacts
```

Per-workload commands inside any `v{1,2,3}/workloads/<category>/<name>/`:

```sh
just build               # Build out.wasm deterministically from source
just verify              # Strict spec-tier check + dual-oracle V8 & Wasmtime 2x check
just clean               # Remove intermediate build artifacts
just info                # Print workload metadata
```

## Licensing & Attribution

Original code and build infrastructure in **glorp** are licensed under the [MIT License](LICENSE).
Third-party libraries, standards, algorithms, and upstream credits are documented in [NOTICE](NOTICE) and in each workload's `meta.json`.
