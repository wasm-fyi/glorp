LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint --release --boundscheck=off -Os
CFLAGS := --target=wasm32 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/wasm3_types.d src/leb128.d src/corpus.d src/validator.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/val_rt.wasm: src/val_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): $(DSRCS) obj/val_rt.wasm Makefile | obj
	$(LDC) $(DFLAGS) -c -of=obj/val_d.o $(DSRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all \
		obj/val_d.o obj/glorp_shim.o obj/xxhash.o -o obj/d_part.wasm
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-exception-handling \
		--enable-tail-call --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue \
		obj/d_part.wasm env obj/val_rt.wasm env -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
