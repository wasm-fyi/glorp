LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint --release --boundscheck=off -O2
CFLAGS := --target=wasm32 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib
SRCS := src/sha256_scalar.d src/sha256_simd4.d src/main.d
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
