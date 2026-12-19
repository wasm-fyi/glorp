CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=262144u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

OBJS := obj/dwp_merge.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/dwp_merge.o: src/dwp_merge.c src/dwp_merge.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/dwp_merge.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/ec_const.wasm: src/ec_const.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/ec_const.wasm Makefile
	wasm-merge obj/core.wasm main obj/ec_const.wasm ec_const \
		--enable-extended-const --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
