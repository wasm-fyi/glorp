LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+extended-const,+multimemory,+bulk-memory,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const -mmultimemory \
          -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/arena.d src/morton.d src/lidar_gen.d src/octree_codec.d src/rans.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/wasm_rt.c src/simd_quant.c src/stream_slab.wat Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/octree_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o obj/wasm_rt.o
	$(CC) $(CFLAGS) -c src/simd_quant.c -o obj/simd_quant.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all \
		-o obj/core.wasm obj/octree_d.o obj/wasm_rt.o obj/simd_quant.o obj/xxhash.o
	wasm-tools parse src/stream_slab.wat -o obj/stream_slab.wasm
	wasm-merge obj/core.wasm main obj/stream_slab.wasm stream_slab \
		--enable-memory64 --enable-multimemory --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-reference-types --enable-multivalue \
		--enable-mutable-globals -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
