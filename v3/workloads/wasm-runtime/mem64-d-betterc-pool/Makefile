LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
	-mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
	--release --boundscheck=off -O3

CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152u \
	-DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

SRCS := src/types.d src/slab_pool.d src/interval_tree.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all \
		-o $(TARGET) bench.o glorp_shim.o xxhash.o
	rm -f bench.o glorp_shim.o xxhash.o
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o glorp_shim.o xxhash.o
