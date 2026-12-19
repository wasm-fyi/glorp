CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=524288u -DXXH_NO_XXH3 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

OBJS := obj/magic_sets.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/magic_sets.o: src/magic_sets.c src/magic_sets.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/magic_sets.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/bh64_rt.wasm: src/bh64_rt.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/bh64_rt.wasm Makefile
	wasm-merge obj/core.wasm main obj/bh64_rt.wasm bh64 \
		--enable-memory64 --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
