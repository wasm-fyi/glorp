LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const -O3 --release --boundscheck=off
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -nostdlib -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_XXH3 -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -I../../../../vendor/xxHash

DSRCS := src/ehash_types.d src/bucket.d src/directory.d src/main.d
SHIM_C := ../../../../shared/wasm_shim/glorp_shim.c
XXH_C := ../../../../vendor/xxHash/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=ehash_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c $(SHIM_C) -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(XXH_C) -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) ehash_d.o glorp_shim.o xxhash.o
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-extended-const -O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm3 $(TARGET)
	rm -f ehash_d.o glorp_shim.o xxhash.o

clean:
	rm -f $(TARGET) ehash_d.o glorp_shim.o xxhash.o
