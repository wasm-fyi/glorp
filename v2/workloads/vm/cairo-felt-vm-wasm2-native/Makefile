LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
B3_DIR := ../../../../vendor/BLAKE3/c

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -Os
CFLAGS := --target=wasm64 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152ULL \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(B3_DIR)

DSRCS := src/felt252.d src/cairo_isa.d src/cairo_hints.d src/cairo_programs.d src/cairo_vm.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/cairo_bh64_rt.wasm: src/cairo_bh64_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

obj/cairo_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3.o: $(B3_DIR)/blake3.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3_dispatch.o: $(B3_DIR)/blake3_dispatch.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3_portable.o: $(B3_DIR)/blake3_portable.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/d_part.wasm: obj/cairo_d.o obj/glorp_shim.o obj/xxhash.o obj/blake3.o obj/blake3_dispatch.o obj/blake3_portable.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $^ -o $@

$(TARGET): obj/d_part.wasm obj/cairo_bh64_rt.wasm Makefile
	$(WASM_MERGE) --enable-memory64 --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue \
		--enable-reference-types \
		obj/d_part.wasm env obj/cairo_bh64_rt.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
