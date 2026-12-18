# glorp Workload Builder Guide

Every workload lives in `v{1,2,3}/workloads/<category>/<name>/` as a **standalone, full project** with native project files, `src/` source tree, `meta.json`, `justfile`, and reproducible `out.wasm`.

## Mandatory Quality & Verification Gates
1. **No synthetic spin-loops or toy microbenchmarks.** Implement real, substantive algorithms/engines/parsers/codecs/solvers/VMs operating on deterministic embedded or procedurally synthesized data.
2. **Real open-source libraries preferred where appropriate!**
   - **C / C++**: Link real vendored libraries from `../../../../vendor/<lib>` using `../../../../shared/wasm_shim/` (`glorp_shim.c`, `glorp_math_fmt.c`, `-I../../../../shared/wasm_shim/include`, call `glorp_heap_reset()` at start of `benchmark()`!).
   - **Rust**: Use real pure-Rust crates in `Cargo.toml` (`default-features = false` / `alloc` or `std` where zero-import!) with `Cargo.lock` committed.
   - **Go / TinyGo**: Use Go stdlib (`crypto/*`, `compress/*`, `encoding/*`, `math/big`, `container/heap`, `sort`, `net/url`, `html`, etc.) or pure Go modules.
   - **Zig**: Use Zig `std.*` (`std.crypto`, `std.compress`, `std.json`, `std.hash`, `std.math`, `std.sort`, `std.PriorityQueue`, `std.Treap`) with `std.heap.FixedBufferAllocator` reset each call.
   - **MoonBit**: Use `moonbitlang/core` collections, JSON, BigInt, Buffer, Deque, PriorityQueue (ZERO `println`!).
3. **Pure & Idempotent (`imports: "none"`):** Calling `benchmark()` twice in the same Wasm instance MUST return the exact same `u32` or `u64` checksum with zero unbounded memory leaks and zero host imports.
4. **Strict Tier Compliance:**
   - `v1`: MUST pass `wasm-tools validate --features=wasm1`.
   - `v2`: MUST pass `--features=wasm2` AND REJECT under `--features=wasm1`.
   - `v3`: MUST pass `--features=wasm3` AND REJECT under `--features=wasm2`.
5. **Exact Attribution in `meta.json`:** Whenever a workload uses a vendored library, Cargo crate, or upstream OSS project, set `upstream` accurately (`name`, `version`, `repository`, `license`). Otherwise use `{"name":"glorp","version":"1.0.0","repository":"https://github.com/wasm-fyi/glorp","license":"MIT"}`.
6. **Keep Disk Clean:** In every `justfile` `build` recipe, after copying `out.wasm`, clean heavy intermediate directories (`target/`, `.zig-cache/`, `zig-out/`, `_build/`, `.nimcache/`, `obj/`, `llvm/`) OR provide `just clean` and run `just clean`? Wait: `just build` should leave `out.wasm` intact and clean bulky build caches (`rm -rf target .zig-cache zig-out _build .nimcache obj llvm *.o`) so 3,000 projects don't fill 100 GB of disk!
7. **Always Verify:** After `just build`, run:
   ```sh
   node /Users/work/Code/Wasmfyi/glorp/scripts/verify.mjs <workload-dir> --record-expected
   just verify
   ```

## Exact Verified Build Recipes by Language & Tier

### 1. C (`clang` LLVM 23 / 20 / 18)
- Compilers: `/opt/homebrew/opt/llvm/bin/clang` (default/llvm-23), `/opt/homebrew/opt/llvm@20/bin/clang` (llvm-20), `/opt/homebrew/opt/llvm@18/bin/clang` (llvm-18).
- **v1**: `--target=wasm32 -O3 -mcpu=mvp -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export-dynamic`
  - With shim + vendor lib: add `-I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include` and compile `../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c`.
- **v2**: `--target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export-dynamic` (use `<wasm_simd128.h>` or bulk-memory/sign-ext/sat-f2i so it rejects `wasm1`!).
- **v3**:
  - `memory64`: `--target=wasm64 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const -nostdlib -Wl,--no-entry -Wl,--export-dynamic`
  - or `wasm32` relaxed-simd / tail-call: `--target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const -mmultimemory -nostdlib -Wl,--no-entry -Wl,--export-dynamic` (actively use `wasm_*_relaxed_*` or `__attribute__((musttail))`!).

### 2. C++ (`clang++` LLVM 23 / 20)
- Same as C with `/opt/homebrew/opt/llvm/bin/clang++ -std=c++20 -fno-exceptions -fno-rtti`.
- Provide `void *operator new(size_t s) { return glorp_malloc(s); } void operator delete(void *p) noexcept { glorp_free(p); }` if using `new`/`delete` with `glorp_shim.c`.

### 3. Rust (`cargo` via `rustup`)
- **CRITICAL:** In `justfile`, always prepend rustup's bin dir: `export PATH="$(dirname "$(rustup which cargo)"):$PATH"`.
- `.cargo/config.toml`:
  ```toml
  [target.wasm32-unknown-unknown]
  linker = "/opt/homebrew/bin/wasm-ld"
  rustflags = [
    "-C", "linker-flavor=wasm-ld",
    # v1:
    "-C", "target-cpu=mvp",
    "-C", "target-feature=-bulk-memory,-bulk-memory-opt,-sign-ext,-nontrapping-fptoint,-mutable-globals,-multivalue,-reference-types",
    # v2:
    # "-C", "target-feature=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue,+reference-types",
    # v3:
    # "-C", "target-feature=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue,+reference-types,+tail-call,+relaxed-simd,+extended-const",
  ]
  ```
- Note for `v1` Rust with real crates: if a crate pulls in `std`/LLVM sign-ext or bulk-memory ops on `v1`, prefer `#![no_std]` + `extern crate alloc` (with a tiny resettable bump `GlobalAlloc`) OR pure `#![no_std]` crates (`miniz_oxide`, `sha2`, `blake3`, `chacha20poly1305`, `lz4_flex`, `serde_json` with `default-features=false, features=["alloc"]`, `nom`, `roxmltree`, `qoi`, `crc32fast`, `xxhash-rust`, `rand_chacha`, etc.), and confirm `wasm-tools validate --features=wasm1` passes!
- In `v3` Rust, actively use `core::arch::wasm32::*` relaxed SIMD (`f32x4_relaxed_madd`, `i32x4_relaxed_dot_i8x16_i7x16_add`, `i8x16_relaxed_swizzle`, `i8x16_relaxed_laneselect`, etc.) so the binary genuinely rejects `wasm2`!
- After `cargo build --target wasm32-unknown-unknown --release`, copy `target/wasm32-unknown-unknown/release/*.wasm` to `out.wasm` and `rm -rf target`.

### 4. Zig (`zig 0.17.1`, `build.zig`)
- Always set `.strip = true` in `build.zig`!
- **v1**: `wasm32-freestanding`, `.cpu_model = .{ .explicit = &std.Target.wasm.cpu.mvp }`
- **v2**: `wasm32-freestanding`, features `+simd128+bulk_memory+sign_ext+nontrapping_fptoint+mutable_globals+multivalue+reference_types` (use `@Vector(4, ...)` SIMD!)
- **v3**: `wasm64-freestanding` (`memory64`!), features `+simd128+bulk_memory+sign_ext+nontrapping_fptoint+mutable_globals+multivalue+reference_types+tail_call+relaxed_simd+extended_const+multimemory`.
- Copy `zig-out/bin/*.wasm` to `out.wasm` and `rm -rf .zig-cache zig-out`.

### 5. AssemblyScript (`asc 0.28.21`)
- Project files: `package.json`, `asconfig.json`, `src/index.ts` (+ helper modules).
- Always `--noAssert --runtime stub` + static `memory.data(...)` buffers so zero imports & 100% idempotent!
- **v1**: `--optimize --noAssert --runtime stub --disable sign-extension --disable mutable-globals --disable nontrapping-f2i --disable bulk-memory --disable simd --disable reference-types --disable multi-value`
- **v2**: `--optimize --noAssert --runtime stub --enable simd --enable bulk-memory --enable sign-extension --enable nontrapping-f2i --enable reference-types --enable multi-value --enable mutable-globals` (use `v128.*` SIMD builtins!)
- **v3**: `--optimize --noAssert --runtime stub --enable simd --enable relaxed-simd --enable bulk-memory --enable sign-extension --enable nontrapping-f2i --enable reference-types --enable multi-value --enable mutable-globals` (actively use `v128.relaxed_*` intrinsics!).

### 6. MoonBit (`moon 0.1.20261207`)
- Project files: `moon.mod` (`name = "glorp/<slug>"`, `version = "0.1.0"`, `source = "src"`), `src/moon.pkg` (`options(link: { "wasm": { "exports": ["benchmark"] } })` or `"wasm-gc"`), `src/*.mbt`.
- ZERO `println` calls (so `imports: "none"`!).
- **v2**: `moon build --release --target wasm`, copy `_build/wasm/release/build/*.wasm` to `out.wasm`, `rm -rf _build`.
- **v3**: `moon build --release --target wasm-gc`, copy `_build/wasm-gc/release/build/*.wasm` to `out.wasm`, `rm -rf _build`. (Emits real Wasm 3.0 GC structs/arrays/casts/subtyping!)

### 7. Go / TinyGo (`tinygo 0.41.1` + Go 1.26.0)
- **CRITICAL:** Always set `GOROOT="$HOME/.gvm/gos/go1.26.0" PATH="$HOME/.gvm/gos/go1.26.0/bin:$PATH"`.
- **v1**: `tinygo build -target=wasm-unknown -opt=2 -scheduler=none -gc=leaking -no-debug -o out.wasm ./src`
- **v2**: `tinygo build -target=../../../../shared/tinygo/wasm2.json -opt=2 -scheduler=none -gc=leaking -no-debug -o out.wasm ./src` (use byte/int arrays/loops that vectorize or sign-extend so it rejects `wasm1`!).
- Keep state resettable & allocations fixed/bounded so double-invocation is 100% idempotent!

### 8. Odin (`odin 2026-12`)
- **v1**: `odin build src -target:freestanding_wasm32 -o:speed -no-entry-point -out:out.wasm`
- **v2**: `odin build src -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-entry-point -out:out.wasm` (use `#simd[4]i32` / `#simd[4]f32` or vectorizable loops so it rejects `wasm1`!).

### 9. C3 (`c3c 0.8.7`)
- **v1**: `c3c compile --target wasm32 --use-stdlib=no --no-entry -O3 -o out.wasm src/*.c3`
- **v2**: `c3c compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3 src/*.c3 && /opt/homebrew/opt/llvm/bin/clang --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib -Wl,--no-entry -Wl,--export-dynamic -o out.wasm llvm/wasm32/*.ll && rm -rf obj llvm`

### 10. Nim (`nim 2.4.4` -> `clang`)
- Include `src/panicoverride.nim` (`proc rawoutput(s: string) = discard` / `proc panic(s: string) {.noreturn.} = (while true: discard)`).
- Compile Nim to C: `nim c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim`
- Link with `clang`:
  - `v1`: `/opt/homebrew/opt/llvm/bin/clang --target=wasm32 -O3 -mcpu=mvp -fno-builtin -nostdlib -I"$(nim dump 2>&1 | grep '/lib$' | head -n1)" -Wl,--no-entry -Wl,--export=benchmark -o out.wasm .nimcache/*.c && rm -rf .nimcache`
  - `v2`: same with `-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint` (ensure SIMD/sign-ext/bulk-memory is emitted!).
  - `v3`: same with `--target=wasm64` (`memory64`! Use `--cpu:wasm32`? Wait: for `wasm64`, pass `-Dint=int32_t` or compile Nim with `--cpu:amd64 --os:standalone --mm:none` -> `clang --target=wasm64` OR `--target=wasm32 -mrelaxed-simd -mtail-call` + C helper using relaxed SIMD!).

### 11. D (`ldc2 1.43.0` `-betterC`)
- **v1**: `ldc2 -mtriple=wasm32-unknown-unknown-wasm -betterC -mcpu=mvp -O3 -c -of=bench.o src/*.d && wasm-ld --no-entry --export=benchmark -o out.wasm bench.o && rm -f bench.o`
- **v2**: `ldc2 -mtriple=wasm32-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -O3 -c -of=bench.o src/*.d && wasm-ld --no-entry --export=benchmark -o out.wasm bench.o && rm -f bench.o`
- **v3**: `ldc2 -mtriple=wasm64-unknown-unknown-wasm -betterC -O3 -c -of=bench.o src/*.d && wasm-ld -mwasm64 --no-entry --export=benchmark -o out.wasm bench.o && rm -f bench.o`

### 12. WAT (`wasm-tools parse`)
- `Makefile` + `justfile` + `meta.json` + `src/main.wat` -> `wasm-tools parse src/main.wat -o out.wasm`.
