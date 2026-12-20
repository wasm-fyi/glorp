# glorp — Real-World WebAssembly Benchmark Corpus

**glorp** is a real-world WebAssembly benchmark corpus compatible with [`wasm.fyi`](https://wasm.fyi) schema 2, with three strict WebAssembly specification tiers. The [README](README.md) records the current tier sizes.

- **`v1/`** — Pure **Wasm 1.0 (MVP)** (`wasm-tools validate --features=wasm1`)
- **`v2/`** — **Wasm 2.0** (`wasm-tools validate --features=wasm2`, strictly rejected under `wasm1`)
- **`v3/`** — **Wasm 3.0** (`wasm-tools validate --features=wasm3`, strictly rejected under `wasm2`)

## Architecture & Invariants

1. **Full-Project Workloads:** Every workload lives in `v{1,2,3}/workloads/<category>/<name>/` as a complete, self-contained project with native build configuration (`Makefile`, `Cargo.toml`, `build.zig`, `moon.mod`+`moon.pkg`, `asconfig.json`+`package.json`, `go.mod`, etc.), `src/` source tree, `meta.json`, `justfile`, and deterministic `out.wasm`.
2. **Zero Imports, Core ABI:** Every workload uses `abi: "core"` and `imports: "none"`. Inputs are deterministically embedded or procedurally synthesized inside the module. The exported entry point (`benchmark` by default) returns an exact `u32` or `u64` checksum verifying the full computed output.
3. **Pure & Idempotent:** Calling the exported entry point twice in the same WebAssembly instance must return the exact same checksum and leave the instance usable for subsequent calls. The optional memory probe checks linear-memory page counts after warm-up. [Verification details](VERIFICATION.md)
4. **Dual-Oracle Determinism:** Every binary is verified against BOTH **V8 (`d8`)** and **Wasmtime (`wasmtime`)** executing the exported entry point twice in a single instance. Both engines must agree bit-for-bit on call 1, call 2, and `meta.json`'s `expected`.
5. **100% Spec Coverage:** Each tier contains the canonical opcode set audited by `scripts/coverage-report.mjs`. The published counts measure static opcode presence.
6. **Fixtures and Complexity.** The [workload registry](workloads.jsonl) records the project, producer and feature metadata. Matched compiler ports share a fixture and checksum. Complexity describes the application scope and its working algorithms.
   - `lightweight`: Crisp, focused real-world parsers/codecs/kernels & spec-corner stress tests (1–6 KB wasm)
   - `medium`: Full single-domain algorithms, codecs, solvers, DSP pipelines, indexes (6–40 KB wasm)
   - `heavy`: Large multi-module engines, compilers, VMs, physics/rendering/crypto pipelines (40–150 KB wasm)
   - `mega`: Absurdly complex, multi-file application suites (full SQL engines, scripting VMs, CPU emulators, full compression/crypto/graphics/ML/solver engines, 150 KB–1+ MB wasm)

## Categories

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
| 30 | `compiler-stress` | Compiler Stress |
| 31 | `cross-compiler` | Cross-Compiler Suites |
| 32 | `dataprocessing` | Data Processing & Pipelines |
| 33 | `ecs` | Entity Component Systems |
| 34 | `storage` | Record Pages & Storage Engines |
| 35 | `telemetry` | Monitoring & Streaming Statistics |

## Producers and Coverage

The [language table](README.md#languages) gives the current counts and binary sizes per language. The [toolchain inventory](docs/TOOLCHAINS.md) documents compiler pins, tier validation and core ABI adaptations. The [blueprint](BLUEPRINT.md) tracks producer families and independently modeled cross-compiler groups.

The coverage report records code, data and custom section payload sizes and static instruction frequencies. Its opcode sequence fingerprints ignore immediates and function ordering to surface workloads with the same instruction shape. Fingerprints describe the emitted modules and can group different algorithms with similar code. They do not establish semantic equivalence or measured dynamic coverage.

## Quick Commands

```sh
just doctor              # Detect installed compilers and runtimes
just build               # Build all tiers in parallel
just verify              # Strictly validate + dual-oracle test all workloads
just manifest            # Generate v1/v2/v3 + combined wasm.fyi schema 2 manifests & catalogs
just coverage            # Audit opcode, proposal, language, category, and size coverage
just stats               # Print corpus summary
```
