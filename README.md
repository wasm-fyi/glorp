<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/readme-headers/header-01-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/readme-headers/header-01-light.svg">
    <img src=".github/readme-headers/header-01-light.svg" alt="wasm.fyi — glorp" width="100%">
  </picture>
</h1>

<p align="center">
  <a href="https://wasm.fyi">website</a> ·
  <a href="https://github.com/wasm-fyi/wasm.fyi">wasm.fyi</a> ·
  <a href="https://github.com/wasm-fyi/oscorp">oscorp</a> ·
  <a href="DESIGN.md">design</a> ·
  <a href="BLUEPRINT.md">blueprint</a> ·
  <a href="NOTICE">notice</a> ·
  <a href="LICENSE">license</a> ·
  <a href="https://github.com/sponsors/JairusSW">sponsor</a>
</p>

`glorp` (**General purpose, Large set of cORPora**) is a **3,000-workload, real-world WebAssembly 1.0 / 2.0 / 3.0 benchmark and conformance corpus** built for [wasm.fyi](https://wasm.fyi).

It pairs three strict WebAssembly specification tiers (`v1` Wasm 1.0 MVP, `v2` Wasm 2.0, and `v3` Wasm 3.0) across **29 real-world application domains**, **12 languages & compilers**, and **dozens of real open-source libraries, crates, and packages** — providing a genuinely hard correctness and performance bar for WebAssembly compilers and runtimes.

## Why glorp?

- **Three strict WebAssembly specification tiers (1,000 workloads each).**
  - `v1/` (**1,000 workloads**): Pure **Wasm 1.0 (MVP)** — strictly passes `wasm-tools validate --features=wasm1` and collectively achieves **100% MVP instruction coverage**.
  - `v2/` (**1,000 workloads**): **Wasm 2.0** — actively exercises 128-bit SIMD (`v128`), bulk memory, sign-extension, saturating float-to-int, multi-value, reference types, and mutable globals; passes `--features=wasm2` and strictly rejects under `--features=wasm1`.
  - `v3/` (**1,000 workloads**): **Wasm 3.0** — actively exercises WasmGC (`struct`/`array`/`i31`/subtyping/casts), typed function references (`call_ref`/`return_call_ref`), tail calls, exception handling (`try_table`/`throw`/`throw_ref`), multi-memory, memory64, relaxed SIMD, extended-const, and branch hinting; passes `--features=wasm3` and strictly rejects under `--features=wasm2`.
- **Real open-source libraries + bespoke multi-subsystem programs.** Combines real vendored permissive-licensed C/C++ libraries (`sqlite3`, `zstd`, `brotli`, `zlib`, `libdeflate`, `lz4`, `miniz`, `bzip2`, `snappy`, `heatshrink`, `lua`, `quickjs-ng`, `wren`, `cJSON`, `yyjson`, `simdjson`, `cmark`, `md4c`, `pugixml`, `tinyxml2`, `mpack`, `tomlc99`, `stb`, `lodepng`, `qoi`, `dr_libs`, `kissfft`, `monocypher`, `BLAKE3`, `xxHash`, `tiny-AES-c`, `libtommath`, `earcut.hpp`, `meshoptimizer`, `tinyexpr`, `picohttpparser`, `tiny-regex-c`, `CRoaring`, `kissat`), real Rust crates from crates.io, Go standard library packages, Zig `std.*`, and MoonBit `moonbitlang/core` alongside bespoke engines and handcrafted WAT spec-corner stress tests. No synthetic spin-loops or toy microbenchmarks.
- **Wide complexity and binary-size distribution.** Spans lightweight focused parsers/codecs/spec-corners (1–8 KiB), medium algorithms and pipelines (8–45 KiB), heavy multi-file subsystems (45–150 KiB), and mega real-world engines (150 KiB–1+ MiB).
- **12 languages & diverse compiler backends.** Balanced across **C** (`clang` LLVM 18/20/23), **C++** (`clang++`), **Rust** (`rustc`/`cargo`), **Zig** (`wasm32` & `wasm64`), **AssemblyScript** (`asc`/Binaryen), **MoonBit** (`--target wasm` & `--target wasm-gc`), **Go** (`tinygo`), **Odin**, **C3**, **Nim**, **D** (`ldc2`), and **WAT** (`wasm-tools parse`), across varied optimization profiles (`-O2`, `-O3`, `-Os`, `-Oz`, `ReleaseFast`, `ReleaseSmall`, `ReleaseSafe`, LTO, non-LTO).
- **Pure core ABI & dual-oracle determinism.** Every binary has `abi: "core"` and `imports: "none"`, embeds deterministic inputs, returns an exact `u32`/`u64` checksum verifying the full computed output, and is verified twice in a single instance against both **V8 (`d8`)** and **Wasmtime (`wasmtime`)** for bit-exact agreement and idempotency.
- **Drop-in `wasm.fyi` schema 2 compatibility.** Emits per-tier (`v1/`, `v2/`, `v3/`) and combined root `manifest.json` and `catalog.json` following `wasm.fyi` schema 2, and works directly with [`oscorp`](https://github.com/wasm-fyi/oscorp) batch diversification.

## Suite composition

| Tier | Wasm Spec | Workloads | Languages | Key Spec Features |
|---|---|---:|---:|---|
| `v1/` | Wasm 1.0 (MVP) | 1,000 | 11 | Pure MVP (171/171 opcodes), IEEE-754 edge cases, `br_table`, `call_indirect`, `memory.grow` |
| `v2/` | Wasm 2.0 | 1,000 | 12 | 128-bit SIMD, bulk memory, sign-ext, saturating f2i, multi-value, reference types, mutable globals |
| `v3/` | Wasm 3.0 | 1,000 | 9 | WasmGC (`struct`/`array`/`i31`/subtyping), typed funcrefs, tail calls, exceptions, multi-memory, memory64, relaxed SIMD, extended-const, branch hinting |
| **Total** | **1.0 + 2.0 + 3.0** | **3,000** | **12** | **29 domains · zero algorithmic overlap · `wasm.fyi` schema 2** |

See [`BLUEPRINT.md`](BLUEPRINT.md) and [`workloads.jsonl`](workloads.jsonl) for the complete 3,000-workload category, language, complexity, and feature matrix.

## Repository layout

```text
glorp/
  justfile                  # Root orchestrator (doctor, build, verify, manifest, coverage, clean)
  DESIGN.md                 # Architecture, dedup rules, and toolchain matrix
  BLUEPRINT.md              # Full 3,000-workload matrix across tiers, domains, and languages
  workloads.jsonl           # Machine-readable deduplication registry
  LICENSE                   # MIT License
  NOTICE                    # Complete third-party library, crate, and algorithm attributions
  LICENSES/                 # Preserved upstream license texts for vendored OSS libraries
  vendor/                   # 39 pinned permissive-licensed open-source C/C++ libraries
  shared/                   # Freestanding zero-import C/C++ Wasm shim & TinyGo Wasm 2.0 target
  scripts/
    toolchains.mjs          # Toolchain auto-detection & versions
    verify.mjs              # Strict tier validation + V8 & Wasmtime dual oracle (2x per instance)
    gen-manifest.mjs        # Generates wasm.fyi schema 2 manifest.json + catalog.json
    coverage-report.mjs     # Disassembles all out.wasm to audit opcode & proposal coverage
    gen-notice.mjs          # Aggregates all upstream attributions into NOTICE
    build-all.mjs           # Parallel build/verify/clean runner
  v1/                       # Wasm 1.0 (MVP) corpus
    justfile
    manifest.json           # wasm.fyi schema 2 manifest
    catalog.json            # wasm.fyi schema 2 catalog
    workloads/<category>/<name>/
      justfile              # build, verify, clean, info
      meta.json             # metadata, upstream attribution, export, expected checksum
      <project files>       # Makefile / Cargo.toml+Cargo.lock / build.zig / moon.mod / go.mod / asconfig.json
      src/...               # full source tree
      out.wasm              # reproducible compiled Wasm binary
  v2/                       # Wasm 2.0 corpus
  v3/                       # Wasm 3.0 corpus
  manifest.json             # Combined wasm.fyi schema 2 manifest across all tiers
  catalog.json              # Combined wasm.fyi schema 2 catalog across all tiers
```

## Build & usage

Requires `just`, `node`, `wasm-tools`, `wasmtime`, `d8` (V8), and the language toolchains listed in `just doctor`.

```sh
# Check local compiler and reference runtime availability
just doctor

# Build all workloads across v1, v2, and v3 (or a single tier)
just build
just build-tier v1

# Strictly validate tier compliance + dual-oracle V8 & Wasmtime verification (2x per instance)
just verify

# Regenerate per-tier and combined wasm.fyi schema 2 manifests & catalogs
just manifest

# Audit opcode, proposal, language, category, and binary-size coverage
just coverage --missing
```

Inside any standalone workload folder `v{1,2,3}/workloads/<category>/<name>/`:

```sh
just build                  # Reproducibly build out.wasm from source
just verify                 # Validate tier compliance + run V8 & Wasmtime twice in one instance
just clean                  # Clean intermediate build artifacts
just info                   # Print workload metadata
```

## Licensing & attribution

Original code, harness scripts, and build infrastructure in `glorp` are licensed under the [MIT License](LICENSE).

Third-party open-source libraries, Rust crates, Go/Zig/MoonBit packages, standards, and upstream copyright notices are attributed in [NOTICE](NOTICE), with vendored upstream license texts preserved in [`LICENSES/`](LICENSES/) and per-workload `upstream` metadata recorded in each `meta.json`.
