LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O2
CFLAGS := --target=wasm64 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/chameleon.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/dict_mem.wat Makefile
	$(LDC) $(DFLAGS) -c -of=chameleon_d.o $(DSRCS)
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all \
		chameleon_d.o glorp_shim.o xxhash.o -o core.wasm
	$(WASM_TOOLS) parse src/dict_mem.wat -o dict_mem.wasm
	$(WASM_MERGE) core.wasm env dict_mem.wasm env \
		--enable-memory64 --enable-multimemory --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		-o $(TARGET)
	rm -f chameleon_d.o glorp_shim.o xxhash.o core.wasm dict_mem.wasm

clean:
	rm -f $(TARGET) chameleon_d.o glorp_shim.o xxhash.o core.wasm dict_mem.wasm
