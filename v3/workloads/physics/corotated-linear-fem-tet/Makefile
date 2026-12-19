LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib -Wall -Wextra

SRCS := src/mat3.d src/mesh.d src/corotated.d src/cg_solver.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/cg_simd.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/cg_simd.c -o cg_simd.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o cg_simd.o
	rm -f bench.o cg_simd.o

clean:
	rm -f $(TARGET) bench.o cg_simd.o
