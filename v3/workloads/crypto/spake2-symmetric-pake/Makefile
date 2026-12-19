CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src

CFLAGS := --target=wasm32 -O2 -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MONO_DIR) -I$(MONO_DIR)/optional

OBJS := obj/glorp_shim.o obj/monocypher.o obj/sha256.o obj/ed25519_ops.o obj/spake2.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sha256.o: src/sha256.c src/sha256.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/ed25519_ops.o: src/ed25519_ops.c src/ed25519_ops.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/spake2.o: src/spake2.c src/spake2.h src/ed25519_ops.h src/sha256.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/spake2.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/pake_v3.wasm: src/pake_v3.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/pake_v3.wasm Makefile
	$(WASM_MERGE) --enable-reference-types --enable-gc --enable-extended-const \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue \
		obj/c_part.wasm main obj/pake_v3.wasm pake_v3 -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
