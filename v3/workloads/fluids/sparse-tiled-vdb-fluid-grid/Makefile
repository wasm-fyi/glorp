CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -std=c11 -O3 -msimd128 -mrelaxed-simd -mtail-call \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -Wall -Wextra \
          -DGLORP_HEAP_BYTES=25165824u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXHASH_DIR)

OBJS := obj/vdb_pool.o obj/vdb_advect.o obj/vdb_pressure.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/vdb_pool.o: src/vdb_pool.c src/vdb_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/vdb_advect.o: src/vdb_advect.c src/vdb_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/vdb_pressure.o: src/vdb_pressure.c src/vdb_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/vdb_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CC) --target=wasm64 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/gc_vdb_tree.wasm: src/gc_vdb_tree.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/gc_vdb_tree.wasm Makefile
	wasm-merge obj/core.wasm main obj/gc_vdb_tree.wasm gc_vdb \
		--enable-gc --enable-memory64 --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-extended-const \
		-o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
