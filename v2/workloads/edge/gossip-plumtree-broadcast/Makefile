NIM := nim
CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=262144 \
	-Isrc -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

SRCS := src/panicoverride.nim src/types.nim src/event_heap.nim src/topology.nim src/plumtree.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c
	$(LD) --no-entry --export=benchmark -z stack-size=262144 --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
