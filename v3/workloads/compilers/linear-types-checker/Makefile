NIM := nim
CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM \
	-Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

SRCS := src/panicoverride.nim src/session_ir.nim src/checker.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/linear_gc_exn.wasm: src/linear_gc_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): Makefile $(SRCS) obj/linear_gc_exn.wasm | obj
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:danger --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all *.o -o obj/nim_part.wasm
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-exception-handling --enable-multivalue --enable-tail-call --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		obj/nim_part.wasm env obj/linear_gc_exn.wasm env -o $(TARGET)
	rm -rf .nimcache obj
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache obj $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
