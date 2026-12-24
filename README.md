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
    <img src=".github/readme-headers/toolchains.svg" width="100%" alt="C and C++ (Clang, LLVM, and c4wa), Rust, Zig (LLVM and self-hosted), AssemblyScript and Binaryen, MoonBit, Go and TinyGo, Odin, C3, Nim, D, WebAssembly Text, Virgil, Grain, Fortran, Motoko, Onyx, JavaScript (Porffor, js2, and jz), Kotlin, Dart, OCaml (wasm_of_ocaml and Wasocaml), Java (TeaVM and J2Wasm), Wa, Wado, WX, Lys, Walt, WebBS, Vivi (ESEngine), Scala.js, V, Swift, Haskell, Free Pascal, C# (.NET AOT), Scheme (Hoot), Python (Waspy), and Roc">
  </picture>
</p>

## Suite composition

| Tier | Wasm Spec | Workloads | Languages | Compiled `.wasm` | Median / Max Size | Spec Opcode Coverage |
|---|---|---:|---:|---:|---:|---|
| `v1/` | Wasm 1.0 (MVP) | 5,050 | 30 | 1502.5 MiB | 4.2 KiB / 9.8 MiB | **171/171 (100%)** MVP |
| `v2/` | Wasm 2.0 | 4,892 | 29 | 1708.0 MiB | 10.9 KiB / 9.8 MiB | **435/435 (100%)** MVP + Wasm 2.0 + SIMD128 |
| `v3/` | Wasm 3.0 | 4,761 | 22 | 168.7 MiB | 12.2 KiB / 953.4 KiB | **495/495 (100%)** MVP + Wasm 2.0 + GC + typed references + tail calls + exceptions + relaxed SIMD |
| **Total** | **1.0 + 2.0 + 3.0** | **14,703** | **39** | **3379.2 MiB** | **257 B – 9.8 MiB** | **100% across all 3 tiers · 35 domains · 44 primary backend families** |

The corpus includes 8,110 ports across 180 cross-compiler groups, 101 Vivi workloads and 6 compiler-stress workloads. See the [blueprint](BLUEPRINT.md), [verification report](VERIFICATION.md), [toolchain notes](docs/TOOLCHAINS.md), and [workload registry](workloads.jsonl).

## Languages

| Language | Description | Wasm 1.0 | Wasm 2.0 | Wasm 3.0 | Total | Wasm size range |
|---|---|---:|---:|---:|---:|---:|
| AssemblyScript | TypeScript-like language for WebAssembly. | 216 | 178 | 48 | 442 | 1.1 KiB–31.6 KiB |
| C | Systems language used for native libraries and standalone kernels (Clang and direct c4wa). | 421 | 238 | 401 | 1060 | 257 B–873.0 KiB |
| C# | Managed language compiled ahead of time by the .NET Mono WASI runtime. | 162 | 162 | 0 | 324 | 5.0 MiB–9.8 MiB |
| C++ | Systems language with templates, objects, and generic libraries. | 140 | 140 | 294 | 574 | 2.4 KiB–127.6 KiB |
| C3 | C-family systems language with an LLVM backend. | 223 | 236 | 154 | 613 | 479 B–83.1 KiB |
| D | Systems language built here with LDC’s BetterC profile. | 257 | 281 | 303 | 841 | 445 B–950.2 KiB |
| Dart | Application language with a WasmGC backend. | 0 | 0 | 101 | 101 | 5.1 KiB–6.5 KiB |
| Fortran | Numerical computing language built here with LFortran. | 115 | 0 | 0 | 115 | 1.2 KiB–2.5 KiB |
| Go | Go compiled with the standard gc toolchain and WASI reactor runtime. | 157 | 157 | 0 | 314 | 1.8 MiB–5.1 MiB |
| Go (TinyGo) | Go compiled with TinyGo for freestanding Wasm. | 251 | 208 | 0 | 459 | 1.1 KiB–227.0 KiB |
| Grain | Functional language designed for WebAssembly. | 109 | 108 | 99 | 316 | 99.3 KiB–128.9 KiB |
| Haskell | Pure functional language compiled with GHC’s WebAssembly backend. | 0 | 158 | 0 | 158 | 1.1 MiB–1.2 MiB |
| Java | Object-oriented language compiled with TeaVM and J2Wasm. | 113 | 113 | 283 | 509 | 374 B–22.7 KiB |
| JavaScript | Dynamic language compiled directly to Wasm with Porffor, js2 (WasmGC), and jz. | 158 | 267 | 496 | 921 | 492 B–70.2 KiB |
| Kotlin | Statically typed application language with a WasmGC backend. | 0 | 0 | 101 | 101 | 112.5 KiB–113.4 KiB |
| Lys | WebAssembly-focused systems programming language. | 115 | 64 | 0 | 179 | 712 B–1.6 KiB |
| MoonBit | Statically typed language with linear-memory and WasmGC backends. | 123 | 281 | 387 | 791 | 432 B–204.7 KiB |
| Motoko | Actor-oriented language for distributed applications. | 0 | 99 | 100 | 199 | 65.7 KiB–82.5 KiB |
| Nim | Statically typed language compiled through C. | 202 | 233 | 241 | 676 | 507 B–47.5 KiB |
| OCaml | Functional language built with wasm_of_ocaml and the separate Wasocaml Flambda backend. | 0 | 0 | 280 | 280 | 19.3 KiB–53.9 KiB |
| Odin | Data-oriented systems programming language. | 263 | 237 | 0 | 500 | 627 B–56.8 KiB |
| Onyx | Statically typed language that emits Wasm directly. | 115 | 64 | 0 | 179 | 669 B–1.6 KiB |
| Pascal | Pascal compiled with the Free Pascal direct WebAssembly backend. | 163 | 162 | 0 | 325 | 56.7 KiB–59.6 KiB |
| Python | Typed Python compiled directly to Wasm without LLVM via Waspy. | 158 | 163 | 0 | 321 | 7.3 KiB–17.1 KiB |
| Roc | Functional language compiled with Roc’s native non-LLVM dev Wasm backend. | 158 | 0 | 0 | 158 | 259 B–358 B |
| Rust | Systems language with ownership and borrowing. | 220 | 198 | 293 | 711 | 467 B–953.4 KiB |
| Scala | JVM language compiled to bare WasmGC with Scala.js. | 0 | 0 | 184 | 184 | 41.4 KiB–182.1 KiB |
| Scheme | Lisp dialect compiled with Guile Hoot to WasmGC. | 0 | 0 | 182 | 182 | 263.3 KiB–308.4 KiB |
| Swift | Statically typed language compiled with Embedded Swift and LLVM. | 163 | 155 | 180 | 498 | 342 B–9.7 KiB |
| V | Systems programming language with a native SSA-to-Wasm backend. | 157 | 157 | 0 | 314 | 2.3 KiB–11.0 KiB |
| Virgil | Systems language with linear-memory and WasmGC backends. | 115 | 0 | 89 | 204 | 586 B–763.7 KiB |
| Vivi | Entity-component-system language for simulation and games. | 101 | 0 | 0 | 101 | 618 B–1.5 KiB |
| Wa | General-purpose language designed for WebAssembly. | 0 | 115 | 0 | 115 | 12.6 KiB–776.4 KiB |
| Wado | Statically typed language targeting the Wasm Component Model. | 0 | 0 | 101 | 101 | 1.9 KiB–2.9 KiB |
| Walt | JavaScript-like language that emits Wasm directly. | 115 | 65 | 0 | 180 | 456 B–1.2 KiB |
| WAT | WebAssembly’s text format for writing instructions directly. | 22 | 31 | 80 | 133 | 604 B–739.4 KiB |
| WebBS | Low-level language that exposes Wasm memory and control flow. | 114 | 63 | 0 | 177 | 507 B–1.4 KiB |
| WX | Rust-inspired language that compiles directly to Wasm. | 3 | 115 | 0 | 118 | 470 B–1.5 KiB |
| Zig | Systems language compiled with both LLVM and Zig’s self-hosted non-LLVM Wasm backend. | 421 | 444 | 364 | 1229 | 470 B–573.5 KiB |

## Build & usage

To run the corpus from GitHub Actions and submit signed correctness results, see [CI submissions](docs/CI-SUBMISSIONS.md).

Requires `just`, `node`, `wasm-tools`, `wasmtime`, and `d8` (V8). Build recipes use the [pinned producer toolchains](docs/TOOLCHAINS.md).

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

# Generate a verification report with tool versions and corpus checksums
node scripts/verify.mjs --all -j 12 --report

# Audit static opcode pairs, module structure and producer coverage
just coverage --missing
```

Inside any standalone workload folder `v{1,2,3}/workloads/<category>/<name>/`:

```sh
just build                  # Reproducibly build out.wasm from source
just verify                 # Validate tier compliance and run both engines
just clean                  # Clean intermediate build artifacts
cat meta.json               # View workload metadata
```

## Licensing & attribution

Original code, harness scripts, and build infrastructure in `glorp` are licensed under the [MIT License](LICENSE).

Third-party open-source libraries, Rust crates, Go/Zig/MoonBit packages, standards, and upstream copyright notices are attributed in [NOTICE](NOTICE), with vendored upstream license texts preserved in [`LICENSES/`](LICENSES/) and per-workload `upstream` metadata recorded in each `meta.json`.
