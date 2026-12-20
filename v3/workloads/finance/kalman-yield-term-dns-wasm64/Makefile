NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=65536 \
	-Wno-incompatible-pointer-types -Wno-incompatible-function-pointer-types \
	-Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include

SRCS := src/panicoverride.nim src/dns_filter.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS) src/dns_simd.h src/dns_simd.c
	rm -rf .nimcache
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed -t:-msimd128 src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/dns_simd.c src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(LD) -mwasm64 --no-entry --export=benchmark -z stack-size=65536 --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals -O2 $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
