LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -nostdlib -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_NO_XXH3 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/alex_types.d src/linear_model.d src/data_node.d src/model_node.d src/alex_tree.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/alex_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/simd_scan.o: src/simd_scan.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/d_part.wasm: obj/alex_d.o obj/glorp_shim.o obj/xxhash.o obj/simd_scan.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $^ -o $@

obj/alex_v3.wasm: src/alex_v3.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/d_part.wasm obj/alex_v3.wasm Makefile
	$(WASM_MERGE) --enable-memory64 --enable-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		--enable-multivalue --enable-extended-const --enable-reference-types \
		obj/d_part.wasm main obj/alex_v3.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
