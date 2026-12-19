NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -Oz -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576 -Isrc -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.nim src/codec_base85.nim src/panicoverride.nim src/b85_mv.c Makefile
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off -d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -Xclang -target-abi -Xclang experimental-mv -c src/b85_mv.c -o b85_mv.o
	$(CC) $(CFLAGS) -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) --no-entry --export=benchmark --lto-O3 --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) -Oz --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
