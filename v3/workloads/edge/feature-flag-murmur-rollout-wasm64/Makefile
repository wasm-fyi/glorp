NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm64 -O2 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -mno-mutable-globals -mno-multivalue -mno-reference-types -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/murmur3.nim src/predicates.nim src/engine.nim src/main.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/wasm_rt.c
	$(LD) -mwasm64 $(LDFLAGS) *.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
