CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src
AES_DIR := ../../../../vendor/tiny-AES-c

CFLAGS := --target=wasm32 -O2 -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=262144u -DECB=1 -DCBC=0 -DCTR=0 -DAES128=1 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-I$(MONO_DIR) -I$(MONO_DIR)/optional -I$(AES_DIR)

OBJS := obj/glorp_shim.o obj/monocypher.o obj/monocypher-ed25519.o obj/aes.o \
        obj/ristretto255.o obj/aes_gcm.o obj/opaque.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c $(MONO_DIR)/monocypher.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher-ed25519.o: $(MONO_DIR)/optional/monocypher-ed25519.c $(MONO_DIR)/optional/monocypher-ed25519.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/aes.o: $(AES_DIR)/aes.c $(AES_DIR)/aes.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ristretto255.o: src/ristretto255.c src/ristretto255.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/aes_gcm.o: src/aes_gcm.c src/aes_gcm.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/opaque.o: src/opaque.c src/opaque.h src/ristretto255.h src/aes_gcm.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/opaque.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--export=c_opaque_hkdf_mix --gc-sections --strip-all $(OBJS) -o $@

obj/opaque_gc.wasm: src/opaque_gc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/opaque_gc.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-multivalue \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals obj/c_part.wasm env obj/opaque_gc.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
