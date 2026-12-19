CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/binary_fuse.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/binary_fuse.o: src/binary_fuse.c src/binary_fuse.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/binary_fuse.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/fuse_bh.wasm: src/fuse_bh.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/fuse_bh.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/fuse_bh.wasm env \
		--enable-tail-call --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-reference-types --enable-mutable-globals -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
