LDC := ldc2
CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC \
	-mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue,+reference-types \
	--release --boundscheck=off -O3 -Isrc
CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib
SRCS := src/spirv_types.d src/subgroup_simd.d src/workgroup.d src/shaders.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
