CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=262144u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

SRCS := src/actor_lower.c src/main.c $(SHIM_DIR)/glorp_shim.c $(XXHASH_DIR)/xxhash.c
OBJS := obj/actor_lower.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/actor_lower.o: src/actor_lower.c src/actor_ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/actor_ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/actor_mem.wasm: src/actor_mem.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/actor_mem.wasm Makefile
	wasm-merge obj/core.wasm main obj/actor_mem.wasm actor_mem \
		--enable-tail-call --enable-multimemory --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
