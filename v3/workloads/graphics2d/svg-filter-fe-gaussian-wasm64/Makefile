LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib
SRCS := src/surface.d src/filters.d src/dag.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o wasm_rt.o
	$(WASM_OPT) --enable-memory64 --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-simd --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o wasm_rt.o

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
