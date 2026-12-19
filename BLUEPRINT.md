# glorp Blueprint — 3,192 WebAssembly Workloads

The [workload registry](workloads.jsonl) lists every standalone project. The [toolchain notes](docs/TOOLCHAINS.md) record producer pins and core ABI adaptations.

## Tier & Complexity Distribution

| Tier | Wasm Spec | Total | Lightweight | Medium | Heavy | Mega | Other |
|---|---|---:|---:|---:|---:|---:|---:|
| `v1/` | Wasm 1.0 | 1,072 | 375 | 441 | 148 | 35 | 73 |
| `v2/` | Wasm 2.0 | 1,031 | 200 | 546 | 199 | 69 | 17 |
| `v3/` | Wasm 3.0 | 1,089 | 144 | 434 | 374 | 132 | 5 |

Other includes legacy complexity labels and entries without a complexity field.

## Backend Families

`backend_family` identifies the primary producer. `backend_kind` records the compilation path and `intermediate_representation` names the main IR. Nim goes through C and Clang. A separately compiled WAT adapter is listed in `additional_backend_families` wherever it contributes executable Wasm. The table counts each module once.

| Backend family | Kind | v1 | v2 | v3 | Total |
|---|---|---:|---:|---:|---:|
| `binaryen-asc` | binaryen | 98 | 97 | 47 | 242 |
| `dart2wasm-gc` | direct | 0 | 0 | 11 | 11 |
| `grain-binaryen` | binaryen | 0 | 0 | 11 | 11 |
| `kotlin-wasm-gc` | direct | 0 | 0 | 11 | 11 |
| `lfortran-wasm` | direct | 11 | 0 | 0 | 11 |
| `llvm-c3c` | llvm | 96 | 86 | 0 | 182 |
| `llvm-clang` | llvm, transpiled | 303 | 267 | 343 | 913 |
| `llvm-ldc` | llvm | 96 | 86 | 59 | 241 |
| `llvm-odin` | llvm | 97 | 87 | 0 | 184 |
| `llvm-rustc` | llvm | 100 | 91 | 117 | 308 |
| `llvm-tinygo` | llvm | 99 | 88 | 0 | 187 |
| `llvm-zig` | llvm | 99 | 90 | 136 | 325 |
| `lys-native` | direct | 6 | 0 | 0 | 6 |
| `moonbit-native` | direct | 0 | 88 | 220 | 308 |
| `motoko-moc` | direct | 0 | 0 | 11 | 11 |
| `onyx-native` | direct | 11 | 0 | 0 | 11 |
| `porffor-native` | direct | 0 | 0 | 11 | 11 |
| `teavm-wasm-gc` | direct | 0 | 0 | 11 | 11 |
| `virgil-v3c` | direct | 11 | 0 | 0 | 11 |
| `vivi-native` | direct | 2 | 0 | 0 | 2 |
| `wa-native` | direct | 0 | 11 | 0 | 11 |
| `wado-native` | direct | 0 | 0 | 11 | 11 |
| `walt-native` | direct | 11 | 0 | 0 | 11 |
| `wasm_of_ocaml` | direct | 0 | 0 | 11 | 11 |
| `wat-handcrafted` | handcrafted | 21 | 29 | 79 | 129 |
| `webbs-native` | direct | 11 | 0 | 0 | 11 |
| `wx-native` | direct | 0 | 11 | 0 | 11 |

## Runtime Models and Provenance

Runtime models describe the emitted storage types. Modules with both GC objects and linear memory use `wasm-gc+linear-memory`. An upstream library attribution can describe the main algorithm or a linked supporting routine. Cross-compiler and stress labels describe the fixture’s purpose and can coexist with a separate upstream attribution.

| Runtime model | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `linear-memory` | 1072 | 1030 | 719 | 2821 |
| `no-managed-storage` | 0 | 1 | 0 | 1 |
| `wasm-gc` | 0 | 0 | 134 | 134 |
| `wasm-gc+linear-memory` | 0 | 0 | 236 | 236 |

| Provenance | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| upstream-library | 197 | 268 | 774 | 1239 |
| derived-benchmark | 805 | 732 | 226 | 1763 |
| cross-compiler | 69 | 30 | 88 | 187 |
| adversarial-stress | 1 | 1 | 1 | 3 |

## Cross-Compiler Groups

Every port uses the same deterministic fixture and a checksum computed independently by the [Python reference models](scripts/cross-compiler/reference.py). The [reference check](scripts/cross-compiler/check.mjs) compares those values with every group declaration. The regular verifier checks the actual binaries with V8 and Wasmtime.

| Group | Fixture | Backends | Expected i32 |
|---|---|---:|---:|
| `document-edit-path` | Weighted edit distance and edit-script reconstruction for document revisions. | 17 | 594885 |
| `image-edge-histogram` | Sobel gradients, non-maximum suppression and orientation histograms. | 17 | 6271460 |
| `link-graph-rank` | Builds compressed adjacency for eight site crawls and computes fixed-point link rank. | 16 | 16428596 |
| `panorama-seam-carve` | Removes six minimum-energy vertical seams from each of eight grayscale panoramas. | 16 | 16592726 |
| `parcel-radix-dispatch` | Stable radix ordering and parcel weight reconciliation across 24 distribution centers. | 16 | 6929285 |
| `route-grid` | Dijkstra routing over a directed cost grid with intermittent blocked roads. | 18 | 11601025 |
| `stream-signatures` | Aho-Corasick matching over symbol streams with inherited suffix matches. | 17 | 5966995 |
| `telemetry-lzss` | Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches. | 17 | 6290221 |
| `terrain-components` | Union-find labeling of islands in tiled categorical terrain with per-region bounds. | 18 | 3652409 |
| `warehouse-hash-join` | Build-side chaining and grouped fact/dimension aggregation with duplicate keys. | 18 | 15999026 |
| `weighted-calendar` | Stable sort, binary-search predecessor index, DP and optimal job reconstruction. | 17 | 10363262 |

## Compiler Stress

- V1 packet dispatch exercises a 192-class branch table, deep structured control flow, cyclic validation and guarded numeric traps.
- V2 signal filtering carries integer, floating-point and SIMD state through multi-value loops. A bounded memory grow is followed by a partially overlapping copy across the old page boundary.
- V3 query execution combines a GC subtype hierarchy, branching casts, indirect and typed-reference tail calls, exception capture and rethrow.

## Coverage Audit

`node scripts/coverage-report.mjs --json` reports all static instruction pairs within function bodies, their occurrence counts and their module counts. It also reports encoded function body sizes, instruction counts, nesting, branch-table targets and pairwise feature co-occurrence. Static pair counts describe the binaries. Hotness depends on runtime execution.

## Language Matrix

The target for the 17 languages added after the original corpus is approximately 91 workloads each. The original v1 tier had 1,000 workloads across 11 language labels, including WAT. Its mean was 90.9. The table records the current counts across all tiers.

| Language | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| AssemblyScript | 98 | 97 | 47 | 242 |
| C | 108 | 91 | 157 | 356 |
| C++ | 99 | 90 | 136 | 325 |
| C3 | 96 | 86 | 0 | 182 |
| D | 96 | 86 | 59 | 241 |
| Dart | 0 | 0 | 11 | 11 |
| Fortran | 11 | 0 | 0 | 11 |
| Go (TinyGo) | 99 | 88 | 0 | 187 |
| Grain | 0 | 0 | 11 | 11 |
| Java | 0 | 0 | 11 | 11 |
| JavaScript | 0 | 0 | 11 | 11 |
| Kotlin | 0 | 0 | 11 | 11 |
| Lys | 6 | 0 | 0 | 6 |
| MoonBit | 0 | 88 | 220 | 308 |
| Motoko | 0 | 0 | 11 | 11 |
| Nim | 96 | 86 | 50 | 232 |
| OCaml | 0 | 0 | 11 | 11 |
| Odin | 97 | 87 | 0 | 184 |
| Onyx | 11 | 0 | 0 | 11 |
| Rust | 100 | 91 | 117 | 308 |
| Virgil | 11 | 0 | 0 | 11 |
| Vivi | 2 | 0 | 0 | 2 |
| Wa | 0 | 11 | 0 | 11 |
| Wado | 0 | 0 | 11 | 11 |
| Walt | 11 | 0 | 0 | 11 |
| WAT | 21 | 29 | 79 | 129 |
| WebBS | 11 | 0 | 0 | 11 |
| WX | 0 | 11 | 0 | 11 |
| Zig | 99 | 90 | 136 | 325 |

## Category Matrix (32 Domains)

| Category | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `audio` | 35 | 35 | 35 | 105 |
| `bioinformatics` | 34 | 34 | 34 | 102 |
| `compiler-stress` | 1 | 1 | 1 | 3 |
| `compilers` | 35 | 35 | 35 | 105 |
| `compression` | 35 | 35 | 35 | 105 |
| `cross-compiler` | 69 | 30 | 88 | 187 |
| `crypto` | 35 | 35 | 35 | 105 |
| `databases` | 35 | 35 | 35 | 105 |
| `ecs` | 2 | 0 | 0 | 2 |
| `edge` | 34 | 34 | 34 | 102 |
| `emulators` | 35 | 35 | 35 | 105 |
| `finance` | 34 | 34 | 34 | 102 |
| `fluids` | 34 | 34 | 34 | 102 |
| `gameai` | 34 | 34 | 34 | 102 |
| `geometry` | 35 | 35 | 35 | 105 |
| `graphics2d` | 35 | 35 | 35 | 105 |
| `graphs` | 34 | 34 | 34 | 102 |
| `image` | 35 | 35 | 35 | 105 |
| `indexing` | 35 | 35 | 35 | 105 |
| `linalg` | 35 | 35 | 35 | 105 |
| `ml` | 35 | 35 | 35 | 105 |
| `networking` | 34 | 34 | 34 | 102 |
| `parsing` | 35 | 35 | 35 | 105 |
| `physics` | 35 | 35 | 35 | 105 |
| `rendering3d` | 34 | 34 | 34 | 102 |
| `robotics` | 34 | 34 | 34 | 102 |
| `scientific` | 34 | 34 | 34 | 102 |
| `serialization` | 35 | 35 | 35 | 105 |
| `solvers` | 34 | 34 | 34 | 102 |
| `video` | 34 | 34 | 34 | 102 |
| `vm` | 35 | 35 | 35 | 105 |
| `wasm-runtime` | 32 | 32 | 32 | 96 |

## Real Open-Source Library Integration

Real-world workloads actively compile and link real open-source libraries, crates, and packages rather than hand-rolling every dependency:
- **C / C++ (`vendor/` + `shared/wasm_shim/`)**: 39 pinned permissive-licensed OSS libraries (`sqlite3`, `zstd`, `brotli`, `zlib`, `libdeflate`, `lz4`, `miniz`, `bzip2`, `snappy`, `heatshrink`, `lua`, `quickjs-ng`, `wren`, `cJSON`, `yyjson`, `simdjson`, `cmark`, `md4c`, `pugixml`, `tinyxml2`, `mpack`, `tomlc99`, `stb`, `lodepng`, `qoi`, `dr_libs`, `kissfft`, `monocypher`, `BLAKE3`, `xxHash`, `tiny-AES-c`, `libtommath`, `earcut.hpp`, `meshoptimizer`, `tinyexpr`, `picohttpparser`, `tiny-regex-c`, `CRoaring`, `kissat`) with full licenses in `LICENSES/` and credits in `NOTICE`.
- **Rust (`Cargo.toml` + `Cargo.lock`)**: Real crates from crates.io (`serde_json`, `flate2`, `miniz_oxide`, `lz4_flex`, `ruzstd`, `brotli`, `snap`, `sha2`, `sha3`, `blake2`, `blake3`, `chacha20poly1305`, `aes-gcm`, `ed25519-dalek`, `x25519-dalek`, `nalgebra`, `glam`, `rustfft`, `petgraph`, `pathfinding`, `roaring`, `pulldown-cmark`, `regex-lite`, `nom`, `csv`, `toml`, `quick-xml`, `roxmltree`, `qoi`, `png`, `tiny-skia`, `ttf-parser`, `lyon_tessellation`, `num-bigint`, `rand_chacha`, `wasmparser`, `sqlparser`, `varisat`, etc.).
- **Go / TinyGo (`go.mod`)**: Go standard library packages (`compress/flate`, `compress/gzip`, `compress/lzw`, `crypto/sha256`, `crypto/sha512`, `crypto/aes`, `encoding/json`, `encoding/xml`, `encoding/csv`, `encoding/asn1`, `math/big`, `regexp`, `container/heap`, `net/url`, `html`, `image/png`) + Go OSS modules.
- **Zig (`build.zig`)**: Zig standard library (`std.compress`, `std.crypto`, `std.json`, `std.hash`, `std.math.big`, `std.sort`, `std.Treap`, `std.PriorityQueue`) targeting both `wasm32` and `wasm64`.
- **MoonBit (`moon.mod`)**: `moonbitlang/core` immutable & mutable collections, JSON, BigInt, Buffer, Deque, PriorityQueue targeting both `wasm` (v2) and `wasm-gc` (v3).
