NIM := nim
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=65536 \
	-I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

SRCS := src/panicoverride.nim src/bsdf_types.nim src/disney_bsdf.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/simd_bsdf.c Makefile
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly \
		--nimcache:.nimcache -d:release -d:danger src/main.nim
	$(CC) $(CFLAGS) -Wno-unused-variable -Wno-unused-function -c .nimcache/*.c src/simd_bsdf.c ../../../../shared/wasm_shim/glorp_shim.c
	$(LD) --no-entry --export=benchmark -z stack-size=65536 --gc-sections --strip-all *.o -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
