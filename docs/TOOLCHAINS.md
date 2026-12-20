# Toolchains

Each admitted backend builds a core Wasm module from the workload's own source tree. Layout, target flags and ABI adapters live in its `justfile`. Install the pinned compiler on `PATH` before building. The checked-in binaries require only Wasmtime, V8 and wasm-tools for verification.

## Admitted direct producers

| Producer | Pin | Tier and build requirements |
|---|---|---|
| [Onyx](https://github.com/onyx-lang/onyx/releases/tag/v2611-beta) | v2611-beta | V1 and V2. Use the macOS arm64 compiler-only archive and set `ONYX_PATH` to its extracted root. V2 uses Onyx intrinsics to transfer the fixtures’ working arrays. The custom runtime needs no host services. |
| [Virgil](https://github.com/titzer/virgil/tree/78a59a0f5fae9404abe0ec498fb3e9054077650c) | `78a59a0f5fae9404abe0ec498fb3e9054077650c` | V1 and V3. Put the source tree's `bin` directory and a JDK on `PATH` for the bootstrap launcher on macOS arm64. The V3 builds use `-target=wasm-gc` and call the compiler's heap initializer from a core start section. |
| [Wa](https://github.com/wa-lang/wa/releases/tag/v1.8.0) | 1.8.0 | V2. Use the `unknown` platform and the bundled runtime. |
| [WX](https://github.com/wxlanguage/wx/releases/tag/v0.10.0) | 0.10.0 | V2. The backend emits typed loops and a fixed scratch memory. |
| [Walt](https://www.npmjs.com/package/walt-compiler/v/0.21.0) | 0.21.0 | V1 and V2. Run `npm install` in the standalone project before `just build`. V2 links bulk-memory helpers for the application arrays. |
| [Lys](https://github.com/lys-lang/lys/tree/2157e77771cd2722f466dbb98468450edd4891a2) | 0.1.11-beta.0, `2157e77771cd2722f466dbb98468450edd4891a2` | V1 and V2. Build the checkout with `npm ci` and use its `dist/bin.js` as `lys`. V2 links bulk-memory helpers for the application arrays. The admitted Lys ports meet the independent checksums. The newer fixtures use explicit `continue` statements to emit loop back edges. Other ports encountered wrong results or a bounds trap and were left out. |
| [WebBS](https://github.com/mx-scissortail/WebBS/tree/49ff8f184126bf9abbaf1899781daad475de4be1) | `49ff8f184126bf9abbaf1899781daad475de4be1` | V1 and V2. Set `WEBBS_COMPILER` to the checkout's `compiler` directory. The build script resolves the compiler's browser-style imports locally. V2 links the guest memory to bulk-memory helpers. |
| [LFortran](https://github.com/lfortran/lfortran/releases/tag/v0.71.0) | 0.71.0 | V1. The conda-forge arm64 build supports the native `--backend=wasm`. Removing the WASI command entry leaves the scalar benchmark export and prunes host calls. Homebrew Flang 23.1.7 rejected wasm32 during target lowering. |
| [Grain](https://github.com/grain-lang/grain/releases/tag/grain-v0.7.3) | 0.7.3 | V3. Uses Grain's array and number libraries. Link ranking, seam carving and parcel dispatch use fixed-width division and elide runtime type information for reproducible builds across checkout paths. The adapter decodes the tagged immediate result and traps on fatal diagnostic I/O. |
| [Wado](https://github.com/wado-lang/wado/releases/tag/v0.0.55) | 0.0.55 | V3. Build the library world, unbundle the core modules and link the generated allocator locally. The component serves as a build intermediate. |
| [Porffor direct Wasm](https://github.com/CanadaHonk/porffor/tree/ba4813d21a5b1f013d2beaf9973ae25d84c340c1) | 0.61.12, `ba4813d21a5b1f013d2beaf9973ae25d84c340c1` | V3. Install the pinned source checkout's dependencies with `npm install --omit optional --ignore-scripts` and add that checkout to `PATH`. The newer alpha 27 and 28 CLI builds route native output through C. The pinned compiler emits Wasm directly and the adapter unwraps its result pair. Explicitly sized backing buffers support the larger fixtures. The Rice codec and patched-column bitpacking ports failed checksum checks with this compiler. The JavaScript workload set includes standalone bitmap rollup and tone-curve fixtures. |
| [Dart standalone](https://dart.dev/tools/dart-compile) | Dart SDK 3.14.3 | V3. `dart compile wasm --standalone -O4` followed by a version-checked adapter for the decimal checksum channel. The adapter keeps the execution in core Wasm and traps on unsupported runtime services. |
| [Kotlin/Wasm](https://github.com/JetBrains/kotlin/releases/tag/v2.5.0) | Kotlin 2.5.0 | V3. Put `kotlinc-wasm` on `PATH` and set `KOTLIN_WASM_STDLIB` to [the WASI klib](https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib-wasm-wasi/2.5.0/kotlin-stdlib-wasm-wasi-2.5.0.klib). The scalar export runs without the optional entropy service. |
| [Motoko](https://github.com/caffeinelabs/motoko/releases/tag/2.3.1) | 2.3.1, source `0kc39ppp-h001zh21-1dbdasnl-20f85h9n` | V3. A version-checked adapter retains one-time initialization and exports the compiler's small-integer result. Any diagnostic I/O traps inside the module. |
| [Wasm_of_ocaml](https://ocaml.org/p/wasm_of_ocaml-compiler/6.5.0) | OCaml 5.5.1 and wasm_of_ocaml-compiler 6.5.0 | V3. Install the compiler with opam. The WASI build registers an OCaml closure once and invokes it for every benchmark call. A core adapter contains the linear memory services and uses a fixed seed for runtime initialization. |
| [TeaVM](https://github.com/konsoletyper/teavm/tree/0.17.0) | 0.17.0, JDK 25.0.4, Maven 3.9.12 | V3. Use the Java bytecode-to-WasmGC backend. Keeping the numeric export and pruning the browser entry removes the JS runtime dependencies. The adapter supplies the module's linear memory. |
| [Vivi](https://github.com/esengine/vivi/tree/e48c19b0933c2c51d02f70cb6bc8879ee6f367db) | `e48c19b0933c2c51d02f70cb6bc8879ee6f367db` | V1. Build the `vivi-cli` Cargo package. The Vivi workloads run native ECS systems and use a core adapter to read the checksum from the guest mailbox. Shared fixtures schedule independent cases as entities, then execute their jobs in query order. |

The cross-compiler matrix also uses Clang 23.1.7 and AssemblyScript 0.28.21. Packaging uses Binaryen 130 and wasm-tools 1.260.0. The availability of a backend in a historical tier does not imply that its latest compiler can rebuild those artifacts byte-for-byte. The shipped modules and their declared producer versions are the verification targets.

## Expansion build profiles

These profiles built standalone application fixtures and passed strict tier validation, both execution oracles, and the same-instance memory probe.

| Producer | Wasm 1.0 | Wasm 2.0 | Wasm 3.0 |
|---|---|---|---|
| Clang and LLD 23.1.7 | Freestanding wasm32, MVP CPU | wasm32 with bulk initialization of per-case working buffers | Freestanding wasm64 with memory64-backed working buffers |
| Zig 0.17.1 with LLVM | wasm32-freestanding, MVP CPU | wasm32-freestanding with bulk initialization | wasm64-freestanding with memory64-backed working buffers |
| LDC 1.43.0 with LLD 23.1.7 | BetterC wasm32, MVP CPU | BetterC wasm32 with bulk initialization | BetterC wasm64 linked with `-mwasm64` |
| Rust 1.99.0 (`b940084d7`) with LLD 23.1.7 | `no_std` wasm32, MVP CPU, compressed linker relocations | `no_std` wasm32 with bulk initialization or SIMD128 | Relaxed SIMD selects the calibration curve for each sensor lane |
| AssemblyScript 0.28.21 | Stub runtime with post-MVP features disabled | Stub runtime with bulk initialization or SIMD128 | Relaxed SIMD selects the calibration curve for each sensor lane |
| TinyGo 0.41.1 with Go 1.26.0 | Freestanding wasm32 with post-MVP features disabled in the local target | Native bulk clearing of reusable working buffers | |
| C3 0.8.7 with Clang and LLD 23.1.7 | Freestanding wasm32 LLVM IR, compiled for the MVP CPU | LLVM IR linked to a bulk-memory buffer reset for each case | Freestanding wasm64 LLVM IR using 64-bit indexing |
| Odin dev-2026-12 (`709b1cf51`) | Freestanding wasm32 with Binaryen 130 lowering memory initialization | Freestanding wasm32 with bulk clearing of per-case arrays | |
| WX 0.10.0 | Binaryen 130 eliminated multi-value control flow in the meter, cache and sensor fixtures | Direct multi-value control flow | |
| MoonBit 0.1.20261207 (`454d7df`) | Linear-memory output with Binaryen 130 lowering bulk operations, sign extensions and saturating conversions | Linear-memory output using bulk initialization of fixed arrays | WasmGC fixed arrays processed with custom descriptors disabled in Binaryen |
| Nim 2.4.4 with Clang and LLD 23.1.7 | Standalone wasm32 via Nim's C backend, with Binaryen 130 sign-extension lowering | wasm32 via C with bulk clearing of per-case arrays | Standalone wasm64 via Nim's C backend and Clang |

The Wa 1.8.0 test used the unknown platform and the meter-rollup source. Its emitted module failed MVP validation on a multi-result signature. The same signature class persisted after pruning the unrelated exports and running Binaryen dead-code elimination and optimization.

The optimized WX wayfinding build retained a multi-value signature and failed MVP validation. The three admitted MVP WX fixtures also have separately verified native Wasm 2.0 builds. The Rust and AssemblyScript calibration fixtures use a mask of all-zero or all-one bits in each lane, giving the same output under standard and relaxed SIMD selection.

The meter-rollup builds from Wado, Dart, Kotlin, Wasm_of_ocaml, and TeaVM fail Wasm 2.0 validation on GC types. The Motoko build fails on its 64-bit table and the pinned direct Porffor build fails on an exception instruction. These results apply to the tested compiler profiles and fixture.

Separate core profiles passed Wasm 2.0 validation and the dual-oracle memory probe. Motoko 2.3.1 uses Binaryen 130 to lower its 64-bit memory and tables. Porffor 0.61.12 uses its direct backend with WebAssembly exceptions disabled and retains multi-value results. Grain 0.7.3 disables tail calls for Wasm 2.0. The Wasm 1.0 Grain profile also lowers bulk operations and sign extensions.

TeaVM 0.11.0 uses JDK 21.0.13.1 and its original linear-memory backend for the Wasm 1.0 and 2.0 profiles. These profiles report `teavm-wasm-linear` as their producer family. The adapter supplies a fixed accounting clock and traps on diagnostics. Binaryen 130 lowers bulk operations for the MVP profile. TeaVM removed its original linear-memory backend in 0.14.0. [TeaVM 0.14.0 release notes](https://github.com/konsoletyper/teavm/discussions/1183)

C3 link recipes strip path-bearing DWARF sections. Odin maps project paths in runtime diagnostics to relative paths. The ownership checker builds without ThinLTO to keep its function order reproducible between checkouts. The Zig B-tree build strips checkout paths from debug sections. The Nim graph and line-breaking ports use named templates for their local list operations to keep checkout-dependent closure type IDs out of their binaries. The scalar SIMD ports use SIMDe 0.8.2 with Clang SIMD disabled, so the original vector API executes with scalar semantics.

Rust 1.99.0 (`b940084d7`) can also build the native `wasm64-unknown-unknown` target. The standalone recipe uses Cargo's `build-std` with the pinned `rust-src` component and links a local trap handler with LLD 23.1.7.

The V2 Walt, WebBS and Lys helpers implement the same working-buffer copies and clears as their scalar profiles. Each link resolves those functions and the associated memory inside a zero-import core module. Their metadata records WAT as an additional producer. The pinned Lys source includes an Apache 2.0 license file. Its package metadata declares MIT. Compiler source attributions link the repository license text in [LICENSES](../LICENSES/).

## New producer profiles

These profiles use V8 16.2.67, Wasmtime 46.0.1, and wasm-tools 1.260.0. Each qualified tier listed below has a standalone project in the corpus.

| Target | Result |
|---|---|
| [Scala.js](https://www.scala-js.org/news/2026/11/18/announcing-scalajs-1.23.0/) | Scala 2.13.18 and Scala.js 1.23.0 emitted a 186,424-byte zero-import freight ledger as a bare `WasmModule`. Its collections and event types use WasmGC. It passed Wasm 3.0 validation, Wasm 2.0 rejection, both oracles, and a byte-identical clean rebuild. The Scala 3.10.1 build compiled the source but emitted no Wasm module for the annotated export. |
| [V](https://github.com/vlang/v/releases/tag/weekly.2026.50) | V 0.5.3 (`c5e0272`) compiled freight dispatch directly with `-b wasm -prod`. The Wasm 2.0 binary uses `memory.copy` and `memory.fill` for shipment records. Binaryen 130 lowered those instructions for Wasm 1.0. Both zero-import builds passed the verifier and rebuilt byte-for-byte. The native backend rejected local fixed arrays and produced incorrect accesses with global fixed arrays in larger projects. Array-heavy ports use native dynamic arrays allocated once and reused. A Wasm 3.0 profile is unqualified. |
| [Stock Go](https://go.dev/blog/wasmexport) | Go 1.27.1 compiled a warehouse register that uses the standard CSV, URL, JSON and ZIP libraries. The WASI reactor links to a local service module with a core start section for one-time initialization. Both zero-import builds passed the verifier and rebuilt byte-for-byte. The 312 additional projects disable Go build VCS stamping so their outputs reproduce across repository revisions. Binaryen 130 lowered bulk memory, sign extension and saturating conversions for Wasm 1.0. The Wasm 2.0 build is 5,378,381 bytes with a 3,611,046-byte code section. A Wasm 3.0 profile is unqualified. |
| [Embedded Swift](https://www.swift.org/documentation/articles/wasm-getting-started.html) | V1, V2 and V3 with Swift 6.3.3. Set `SWIFT_WASM` and `SWIFT_WASM_CLANG` to the matching swift.org toolchain binaries. Compile Swift to LLVM IR, lower it with the bundled Clang and link with LLD 23.1.7. This path omits Swift's checkout-dependent object module hash. V2 exercises SIMD128 with the `bleeding-edge` CPU profile. V3 indexes through a memory64 linear memory. |
| [Free Pascal](https://github.com/fpc/FPCSource/tree/413000c56d7817204c2d34f8a1b396c7f91ce6a3) | V1 and V2 with Free Pascal 3.3.1. The macOS arm64 bootstrap uses Free Pascal 3.2.4 and the SDK's `usr/lib` via `OPT=-Fl<macOS-SDK>/usr/lib`. Set `FPC_WASM` to `ppcrosswasm32` and `FPC_WASI_UNITS` to the compiled `rtl/units/wasm32-wasip1`. The fixtures use fixed stack storage and prune the unused WASI startup. Binaryen 130 lowers bulk operations for V1. |
| [GHC Wasm](https://github.com/haskell-wasm/ghc-wasm-meta/tree/5f0010a1fcad8bcbf6526be245d0aed0ff4b066e) | V2 with GHC 9.14.1.20261206. Set `GHC_WASM` to the arm64 host cross-compiler. A core start section runs the reactor initializer and one-time `hs_init`. Local services provide deterministic clock values and reject filesystem access. The pinned runtime uses SIMD128 and requires Wasm 2.0. Some ports reclaim managed temporaries before returning from the benchmark so repeated calls stabilize their linear-memory page count. |
| [Wasocaml](https://github.com/OCamlPro/wasocaml/tree/901f9556cf6a1411bc78d0cf8094a8985397ef63) | V3. Build with `--enable-flambda` and set `WASOCAML` to the resulting `ocamlopt`. On the tested macOS Clang compiler, build in GNU C17 mode with `-Wno-error=deprecated-non-prototype -Wno-error=unused-but-set-variable`. The core adapter calls the exported Flambda closure and unwraps its numeric result. |
| [J2Wasm](https://github.com/google/j2cl/tree/c11ce131978d46e009fef25cf95567be04bfbacb) | V3 with Bazel 8.9.0 and JDK 25. Set `J2WASM_SOURCE` to the pinned checkout. The project builds in a local copy of the upstream workspace and corrects a malformed generated macOS linker configuration when it encounters one. The optimized numeric export uses WasmGC and needs no host services. |
| [Hoot](https://codeberg.org/spritely/hoot/commit/d76b42b3a9c737f604e7fd65a4dd5aad88ab746d) | V3 with Guile 3.0.11. Set `HOOT_WASM` to the Hoot executable built with that version. The core adapter captures and decodes the single fixnum returned by the command continuation. Guile 3.0.12 introduced CPS forms that the tested Hoot 0.10.0 release and development revision reject. |
| [.NET WASI AOT](https://github.com/dotnet/runtime/tree/v11.0.1/src/mono/wasi) | V1 and V2 with .NET SDK 11.0.101, the `wasi-experimental` workload, the Mono WASI AOT pack 11.0.1, and WASI SDK 33.0. Set `WASI_SDK33` to the SDK root. The build bundles the assembly with a stable source path and no debug symbols, links the vendored upstream WIT file, extracts the application core, and supplies deterministic local runtime services. Binaryen 130 lowers the core to MVP for V1. The pinned runtime pack lacks `libmono-wasm-eh-wasm.a`, which the native exception build requires. |

## Other evaluated targets

| Target | Result |
|---|---|
| [Wasmin](https://github.com/renatoathaydes/wasmin) | Resolved the legacy dependencies using Dart 2.19.6. The upstream factorial example failed with `unknown variable: n`, and a zero-argument export following the documented syntax also failed during parsing. |
| [Forest](https://github.com/forest-lang/forest-compiler) | Stack LTS 14.18 requires GHC 8.6.5. After disabling the repository’s Nix setup, Stack returned S-9443 because it has no macOS arm64 distribution for that release. The core ABI remains unverified. |
| [Coi](https://github.com/coi/coi) | The compiler built on macOS arm64. Its CLI exposes `--cc-only` and `--keep-cc` for its C++ output, and its final WebAssembly pipeline compiles that C++. This path falls outside the direct-backend scope. |

Standalone projects include their full workload sources and pin the compiler versions used for their binaries.
