LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+extended-const,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib -Wall -Wextra

SRCS := src/types.d src/fem_assembly.d src/sparse_solver.d src/lanczos.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
