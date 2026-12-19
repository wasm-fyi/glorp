NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O2 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.nim src/arp_table.nim src/panicoverride.nim
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
