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
  <a href="DESIGN.md">design</a> ·
  <a href="BLUEPRINT.md">blueprint</a> ·
  <a href="NOTICE">notice</a> ·
  <a href="LICENSE">license</a> ·
  <a href="https://github.com/sponsors/JairusSW">sponsor</a>
</p>

`glorp` (**General purpose, Large set of cORPora**) is a bunch of real-world WebAssembly 1.0 / 2.0 / 3.0 benchmark and conformance corpora built for [wasm.fyi](https://wasm.fyi) and general use by runtime authors to improve their runtimes.

It uses **dozens of real open-source libraries** separated into specific Wasm 1.0, 2.0, and 3.0 collections. The goal is to provide a genuinely hard correctness and performance bar for WebAssembly compilers, interpreters, and transpilers alike.

<p align="center"><strong>Featuring corpora built with these languages and tools</strong></p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset=".github/readme-headers/toolchains.svg#still">
    <img src=".github/readme-headers/toolchains.svg" width="100%" alt="C and C++ (Clang and LLVM), Rust (rustc and Cargo), Zig, AssemblyScript (asc and Binaryen), MoonBit (moon), Go (TinyGo), Odin, C3 (c3c), Nim (with Clang), D (LDC), WebAssembly Text (wasm-tools and WABT), Virgil, Grain, Fortran, Motoko, Onyx, Porffor, Kotlin, Dart, OCaml, and Hoot">
  </picture>
</p>

## Suite composition

| Tier | Wasm Spec | Workloads | Languages | Compiled `.wasm` | Median / Max Size | Spec Opcode Coverage |
|---|---|---:|---:|---:|---:|---|
| `v1/` | Wasm 1.0 (MVP) | 1,000 | 11 | 19.3 MiB | 11.3 KiB / 388.9 KiB | **171/171 (100%)** MVP |
| `v2/` | Wasm 2.0 | 1,000 | 12 | 25.2 MiB | 13.8 KiB / 784.4 KiB | **435/435 (100%)** MVP + Wasm 2.0 + SIMD128 |
| `v3/` | Wasm 3.0 | 1,000 | 9 | 33.7 MiB | 19.3 KiB / 953.4 KiB | **495/495 (100%)** MVP + 2.0 + GC + Funcref + Tail-call + Exn + Relaxed-SIMD (+ 260 `memory64`, 133 `multiMemory`, 128 `branchHinting`, 95 `extendedConst`, 308 `gcSubtyping`) |
| **Total** | **1.0 + 2.0 + 3.0** | **3,000** | **12** | **78.2 MiB** | **1.3 KiB – 953.4 KiB** | **100% across all 3 tiers · 29 domains · 39 vendored libs + 296 upstream attributions** |

See [`BLUEPRINT.md`](BLUEPRINT.md) and [`workloads.jsonl`](workloads.jsonl) for the complete 3,000-workload category, language, complexity, and feature matrix.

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
