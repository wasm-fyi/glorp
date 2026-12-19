CC := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/snobol_vm.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/snobol_vm.o: src/snobol_vm.c src/snobol_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/snobol_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(CC) --target=wasm32 -nostdlib -Wl,--no-entry -Wl,--export=benchmark \
		-Wl,--export=memory -Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/snobol_gc_rt.wasm: src/snobol_gc_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/snobol_gc_rt.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/snobol_gc_rt.wasm sn_rt \
		--enable-gc --enable-tail-call --enable-reference-types \
		--enable-multivalue --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-mutable-globals -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
