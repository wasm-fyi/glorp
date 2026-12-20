NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=4194304u -Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/page.nim src/bptree.nim src/main.nim src/panicoverride.nim src/simd_page.c src/simd_page.h Makefile
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:danger src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/simd_page.c src/glorp64_shim.c
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
