# glorp Master Blueprint — 3,000 Real-World WebAssembly Workloads

Machine-readable dedup registry: [`workloads.jsonl`](workloads.jsonl) (3,000 unique slugs, 0 collisions).

## Tier & Complexity Distribution

| Tier | Wasm Spec | Total | Lightweight | Medium | Heavy | Mega (Fat) |
|---|---|---:|---:|---:|---:|---:|
| `v1/` | Wasm 1.0 (MVP) | 1000 | 396 | 431 | 133 | 40 |
| `v2/` | Wasm 2.0 | 1000 | 203 | 536 | 189 | 72 |
| `v3/` | Wasm 3.0 | 1000 | 144 | 387 | 337 | 132 |
| **Total** | **All Tiers** | **3,000** | **743** | **1354** | **659** | **244** |

## Language & Compiler Matrix

| Language | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| AssemblyScript | 98 | 89 | 47 | 234 |
| C | 100 | 91 | 157 | 348 |
| C++ | 99 | 90 | 136 | 325 |
| C3 | 96 | 86 | 0 | 182 |
| D | 96 | 86 | 59 | 241 |
| Go (TinyGo) | 99 | 88 | 0 | 187 |
| MoonBit | 0 | 88 | 220 | 308 |
| Nim | 96 | 86 | 50 | 232 |
| Odin | 97 | 87 | 0 | 184 |
| Rust | 100 | 91 | 117 | 308 |
| WAT | 20 | 28 | 78 | 126 |
| Zig | 99 | 90 | 136 | 325 |

## Category Matrix (29 Domains)

| Category | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `audio` | 35 | 35 | 35 | 105 |
| `bioinformatics` | 34 | 34 | 34 | 102 |
| `compilers` | 35 | 35 | 35 | 105 |
| `compression` | 35 | 35 | 35 | 105 |
| `crypto` | 35 | 35 | 35 | 105 |
| `databases` | 35 | 35 | 35 | 105 |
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
