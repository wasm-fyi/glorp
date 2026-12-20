LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
SHIM_DIR := ../../../../shared/wasm_shim
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include
SRCS := src/math_stat.d src/garch.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o
	$(WASM_OPT) --enable-memory64 --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-simd --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o glorp_shim.o glorp_math_fmt.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o
