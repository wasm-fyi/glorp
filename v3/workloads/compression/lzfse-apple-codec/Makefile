CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -DGLORP_HEAP_BYTES=4194304u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/fse.o obj/lzvn.o obj/lzfse_codec.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/fse.o: src/fse.c src/lzfse.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/lzvn.o: src/lzvn.c src/lzfse.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/lzfse_codec.o: src/lzfse_codec.c src/lzfse.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/lzfse.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/lzfse_hint.wasm: src/lzfse_hint.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/lzfse_hint.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/lzfse_hint.wasm env \
		--enable-tail-call --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
