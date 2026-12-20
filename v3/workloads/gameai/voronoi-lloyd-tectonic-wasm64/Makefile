NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576 -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/main.nim src/geometry.nim src/voronoi.nim src/tectonic.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm64 --os:standalone --mm:arc --threads:off --tlsEmulation:off -d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/glorp64_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) -mwasm64 $(LDFLAGS) *.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
