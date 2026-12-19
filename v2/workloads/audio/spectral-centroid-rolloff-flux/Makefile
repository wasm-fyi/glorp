NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals -fno-builtin -nostdlib -ffunction-sections -fdata-sections \
	-DGLORP_HEAP_BYTES=65536u -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
SRCS := src/descriptors.nim src/main.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/simd_spec.c Makefile
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/simd_spec.c ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
