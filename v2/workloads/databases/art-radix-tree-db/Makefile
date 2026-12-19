LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC \
	-mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types,+mutable-globals \
	--release --boundscheck=off -O3
CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608u -I$(SHIM_DIR) -I$(SHIM_DIR)/include

SRCS := src/types.d src/node_simd.d src/art.d src/workload.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o
	rm -f bench.o glorp_shim.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o
