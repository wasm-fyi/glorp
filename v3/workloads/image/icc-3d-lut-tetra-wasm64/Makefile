NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm64 -Os -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -DGLORP_HEAP_BYTES=2097152u
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/main.nim src/cube_lut.nim src/tetra.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm64 --os:standalone --mm:arc --threads:off -d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/glorp64_shim.c
	$(LD) -mwasm64 $(LDFLAGS) *.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
