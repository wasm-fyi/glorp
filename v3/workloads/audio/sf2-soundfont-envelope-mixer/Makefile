LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const,+simd128,+relaxed-simd \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304ULL \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/sf2_types.d src/sf2_bank.d src/voice_mixer.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/sf2_bh64.wasm: src/sf2_bh64.wat | obj
	$(WASM_TOOLS) parse $< -o $@

obj/sf2_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/d_part.wasm: obj/sf2_d.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $^ -o $@

$(TARGET): obj/d_part.wasm obj/sf2_bh64.wasm Makefile
	$(WASM_MERGE) --enable-memory64 --enable-extended-const --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		obj/d_part.wasm env obj/sf2_bh64.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
