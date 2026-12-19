LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -flto=full \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          -O3 --release --boundscheck=off
CFLAGS := --target=wasm64 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u \
          -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/dwarf_types.d src/dwarf_builder.d src/dwarf_parser.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/dwarf_gc_rt.wasm: src/dwarf_gc_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): $(DSRCS) obj/dwarf_gc_rt.wasm Makefile | obj
	$(LDC) $(DFLAGS) -c -of=obj/dwarf_d.o $(DSRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all \
		obj/dwarf_d.o obj/glorp_shim.o obj/xxhash.o -o obj/core.wasm
	$(WASM_MERGE) --enable-memory64 --enable-gc --enable-reference-types \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue \
		obj/core.wasm env obj/dwarf_gc_rt.wasm env -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-gc --enable-reference-types \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue -O3 $(TARGET) -o $(TARGET)
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
