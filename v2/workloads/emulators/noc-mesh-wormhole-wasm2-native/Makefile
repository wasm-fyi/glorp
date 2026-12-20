LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
	-mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+simd128 \
	--release --boundscheck=off -O3

CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

DSRCS := src/noc_types.d src/vc_buffer.d src/arbiter.d src/traffic.d src/router.d src/main.d
SHIM_C := $(SHIM_DIR)/glorp_shim.c
XXH_C := $(XXHASH_DIR)/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=noc_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c $(SHIM_C) -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(XXH_C) -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) noc_d.o glorp_shim.o xxhash.o
	rm -f noc_d.o glorp_shim.o xxhash.o

clean:
	rm -f $(TARGET) noc_d.o glorp_shim.o xxhash.o
