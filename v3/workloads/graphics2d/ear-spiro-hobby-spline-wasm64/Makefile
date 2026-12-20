NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include
TARGET := out.wasm
SRCS := src/panicoverride.nim src/band_solver.nim src/spiro.nim src/hobby.nim src/main.nim

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/spiro_simd.c src/spiro_simd.h Makefile
	rm -rf .nimcache
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:danger src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/spiro_simd.c src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
