LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
	-mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+reference-types,+multivalue \
	--release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=4194304 -I$(SHIM_DIR) -I$(SHIM_DIR)/include

SRCS := src/math3d.d src/scene.d src/bvh.d src/packet_tracer.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o
	rm -f bench.o glorp_shim.o glorp_math_fmt.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o
