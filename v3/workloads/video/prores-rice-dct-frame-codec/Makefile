LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -I=src \
          -mattr=+simd128,+relaxed-simd,+extended-const,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304ULL \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/types.d src/scene.d src/dct8x8.d src/bitstream.d src/rice_coder.d src/prores_codec.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/prores_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/prores_simd.o: src/prores_simd.c | obj
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/d_part.wasm: obj/prores_d.o obj/prores_simd.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $^ -o $@

obj/prores_mm.wasm: src/prores_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/d_part.wasm obj/prores_mm.wasm Makefile
	$(WASM_MERGE) --all-features obj/d_part.wasm env obj/prores_mm.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
