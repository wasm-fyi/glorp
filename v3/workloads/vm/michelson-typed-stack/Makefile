CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
BLAKE3_DIR := ../../../../vendor/BLAKE3/c
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O2 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM \
	-DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
	-DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(BLAKE3_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/blake3.o obj/blake3_dispatch.o obj/blake3_portable.o \
	obj/typecheck.o obj/contracts.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3.o: $(BLAKE3_DIR)/blake3.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_dispatch.o: $(BLAKE3_DIR)/blake3_dispatch.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_portable.o: $(BLAKE3_DIR)/blake3_portable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/typecheck.o: src/typecheck.c src/michelson.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/contracts.o: src/contracts.c src/michelson.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/michelson.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/michelson_gc_exn.wasm: src/michelson_gc_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/michelson_gc_exn.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-exception-handling --enable-multivalue --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		obj/c_part.wasm env obj/michelson_gc_exn.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
