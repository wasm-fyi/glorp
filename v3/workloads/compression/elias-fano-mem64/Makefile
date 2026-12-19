LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -nostdlib -fno-builtin -DGLORP_HEAP_BYTES=8388608u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/ef_types.d src/bitvec64.d src/elias_fano.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/ef_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/rt_helpers.o: src/rt_helpers.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: obj/ef_d.o obj/glorp_shim.o obj/xxhash.o obj/rt_helpers.o
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $^ -o $@

obj/ef_exn64.wasm: src/ef_exn64.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/ef_exn64.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/ef_exn64.wasm env \
		--enable-memory64 --enable-exception-handling --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
