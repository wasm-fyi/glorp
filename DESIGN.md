# glorp — Real-World WebAssembly Benchmark Corpus

**glorp** is a large-scale (~3,000 workloads), real-world WebAssembly benchmark corpus compatible with [`wasm.fyi`](https://wasm.fyi) schema 2, split across three strict WebAssembly specification tiers:

- **`v1/` (~1,000 workloads)** — Pure **Wasm 1.0 (MVP)** (`wasm-tools validate --features=wasm1`)
- **`v2/` (~1,000 workloads)** — **Wasm 2.0** (`wasm-tools validate --features=wasm2`, strictly rejected under `wasm1`)
- **`v3/` (~1,000 workloads)** — **Wasm 3.0** (`wasm-tools validate --features=wasm3`, strictly rejected under `wasm2`)

## Architecture & Invariants

1. **Full-Project Workloads:** Every workload lives in `v{1,2,3}/workloads/<category>/<name>/` as a complete, self-contained project with native build configuration (`Makefile`, `Cargo.toml`, `build.zig`, `moon.mod`+`moon.pkg`, `asconfig.json`+`package.json`, `go.mod`, etc.), `src/` source tree, `meta.json`, `justfile`, and deterministic `out.wasm`.
2. **Zero Imports, Core ABI:** Every workload uses `abi: "core"` and `imports: "none"`. Inputs are deterministically embedded or procedurally synthesized inside the module. The exported entry point (`benchmark` by default) returns an exact `u32` or `u64` checksum verifying the full computed output.
3. **Pure & Idempotent:** Calling the exported entry point twice in the same WebAssembly instance must return the exact same checksum with zero unbounded memory growth or one-shot global corruption.
4. **Dual-Oracle Determinism:** Every binary is verified against BOTH **V8 (`d8`)** and **Wasmtime (`wasmtime`)** executing the exported entry point twice in a single instance. Both engines must agree bit-for-bit on call 1, call 2, and `meta.json`'s `expected`.
5. **100% Spec Coverage:** Each tier collectively exercises 100% of the instructions and runtime features in its WebAssembly specification version, continuously audited by `scripts/coverage-report.mjs`.
6. **Zero Overlap & Rich Complexity Distribution:** All ~3,000 workloads are indexed in `workloads.jsonl` and `BLUEPRINT.md` by `(tier, category, name, algorithm, data_structure, language, compiler, complexity, feature_profile)`. Complexity spans four tiers:
   - `lightweight`: Crisp, focused real-world parsers/codecs/kernels & spec-corner stress tests (1–6 KB wasm)
   - `medium`: Full single-domain algorithms, codecs, solvers, DSP pipelines, indexes (6–40 KB wasm)
   - `heavy`: Large multi-module engines, compilers, VMs, physics/rendering/crypto pipelines (40–150 KB wasm)
   - `mega`: Absurdly complex, multi-file application suites (full SQL engines, scripting VMs, CPU emulators, full compression/crypto/graphics/ML/solver engines, 150 KB–1+ MB wasm)

## Categories (28 Domains)

| # | Slug | Human Category |
|---|------|---------------|
| 1 | `compression` | Compression & Archiving |
| 2 | `crypto` | Cryptography & Hashing |
| 3 | `serialization` | Serialization & Wire Formats |
| 4 | `parsing` | Text, Parsing & Lexing |
| 5 | `vm` | Scripting & Bytecode VMs |
| 6 | `compilers` | Compilers, IR & Analyzers |
| 7 | `emulators` | CPU & Hardware Emulators |
| 8 | `databases` | Databases & Query Engines |
| 9 | `indexing` | Search, Indexing & Probabilistic Structures |
| 10 | `image` | Image Codecs & Processing |
| 11 | `graphics2d` | 2D Vector Graphics & Typography |
| 12 | `rendering3d` | 3D Rendering & Ray Tracing |
| 13 | `geometry` | Computational Geometry & Meshes |
| 14 | `audio` | Audio Synthesis & DSP |
| 15 | `video` | Video & Spectral Transforms |
| 16 | `physics` | Physics & Rigid/Soft Body Simulation |
| 17 | `fluids` | Fluid, Particle & Field Simulation |
| 18 | `robotics` | Robotics, Control & SLAM |
| 19 | `linalg` | Linear Algebra & Numerical Methods |
| 20 | `scientific` | Scientific Computing & Arbitrary Precision |
| 21 | `ml` | Machine Learning Inference |
| 22 | `gameai` | Game AI, Search & Procedural Generation |
| 23 | `solvers` | Constraint, SAT & Optimization Solvers |
| 24 | `graphs` | Graph Algorithms & Network Flow |
| 25 | `networking` | Networking, HTTP & Protocol Framing |
| 26 | `edge` | Web, Edge Routing & Policy Engines |
| 27 | `bioinformatics` | Bioinformatics & Genomics |
| 28 | `finance` | Quantitative Finance & Ledgers |
| 29 | `wasm-runtime` | Wasm-Native, GC & Runtime Stress |

## Toolchain Matrix

| Language | Compiler | Tiers | Notes |
|----------|----------|-------|-------|
| C | `clang` (LLVM 22/20/18) | v1, v2, v3 | `-O2`/`-O3`/`-Os`/`-Oz`, wasm32 & wasm64, SIMD, relaxed-simd, tail-call, exceptions |
| C++ | `clang++` (LLVM 22/20) | v1, v2, v3 | Freestanding C++20/23 templates, zero-import core |
| Rust | `rustc` / `cargo` (rustup + `wasm-ld`) | v1, v2, v3 | `#![no_std]` + `alloc`/arena, LTO & non-LTO, opt-level 2/3/s/z |
| Zig | `zig` 0.17.1 | v1, v2, v3 | `wasm32-freestanding` (v1/v2) & `wasm64-freestanding` (v3), ReleaseFast/Small/Safe |
| AssemblyScript | `asc` 0.28.21 | v1, v2, v3 | Binaryen native codegen, stub runtime, SIMD/relaxed-SIMD |
| MoonBit | `moon` | v2, v3 | `--target wasm` (v2 linear memory) & `--target wasm-gc` (v3 real WasmGC!) |
| TinyGo | `tinygo` 0.41.1 (Go 1.26) | v1, v2 | `-target=wasm-unknown -scheduler=none -gc=leaking` |
| Odin | `odin` | v1, v2 | Freestanding `js_wasm32` / `freestanding_wasm32` |
| C3 | `c3c` | v1, v2, v3 | Freestanding `wasm32` / `wasm64` |
| Nim | `nim` -> `clang` | v1, v2 | `--os:standalone --mm:arc/none` compiled to wasm32 via clang |
| D | `ldc2` (`-betterC`) | v1, v2 | `-mtriple=wasm32-unknown-unknown-wasm` |
| WAT | `wasm-tools parse` / `wat2wasm` | v1, v2, v3 | Exact spec corners, full GC/exnref/tail-call/multi-memory/memory64/relaxed-simd/branch-hinting |

## Quick Commands

```sh
just doctor              # Detect installed compilers and runtimes
just build               # Build all tiers in parallel
just verify              # Strictly validate + dual-oracle test all workloads
just manifest            # Generate v1/v2/v3 + combined wasm.fyi schema 2 manifests & catalogs
just coverage            # Audit opcode, proposal, language, category, and size coverage
just stats               # Print corpus summary
```
