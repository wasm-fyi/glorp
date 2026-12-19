LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -Os
CFLAGS := --target=wasm64 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -nostdlib -fno-builtin -DGLORP_HEAP_BYTES=4194304u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/elf64_types.d src/elf64_image.d src/elf64_parser.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/elf_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: obj/elf_d.o obj/glorp_shim.o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $^ -o $@

obj/elf64_exn.wasm: src/elf64_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/elf64_exn.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/elf64_exn.wasm env \
		--enable-memory64 --enable-exception-handling --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -o $@
	$(WASM_OPT) --enable-memory64 --enable-exception-handling --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -Os $@ -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
