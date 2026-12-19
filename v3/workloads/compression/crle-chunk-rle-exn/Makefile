CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O2 -mtail-call -mbulk-memory -msign-ext \
          -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=262144u -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/crle_enc.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/crle_enc.o: src/crle_enc.c src/crle.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/crle.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/crle_exn.wasm: src/crle_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/crle_exn.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/crle_exn.wasm env \
		--enable-exception-handling --enable-tail-call --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		-o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
