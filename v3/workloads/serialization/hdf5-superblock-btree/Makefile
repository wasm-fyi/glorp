LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
LZ4_DIR  := ../../../../vendor/lz4/lib
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O2
CFLAGS := --target=wasm64 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_XXH3 -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(LZ4_DIR) -I$(XXH_DIR)

DSRCS := src/hdf5_types.d src/btree_v2.d src/fractal_heap.d src/dataset.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/hdf5_mem.wat Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/hdf5_d.o $(DSRCS)
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -w -c $(LZ4_DIR)/lz4.c -o obj/lz4.o
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all \
		obj/hdf5_d.o obj/glorp_shim.o obj/lz4.o obj/xxhash.o -o obj/core.wasm
	$(WASM_TOOLS) parse src/hdf5_mem.wat -o obj/hdf5_mem.wasm
	$(WASM_MERGE) obj/core.wasm env obj/hdf5_mem.wasm env \
		--enable-memory64 --enable-multimemory --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		-o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
