NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm64 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=131072 \
	-I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
TARGET := out.wasm
SRCS := src/main.nim src/lambert.nim src/stumpff.nim src/vec3.nim src/panicoverride.nim

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/glorp64_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
