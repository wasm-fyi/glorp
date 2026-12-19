LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+extended-const,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
          -DXXH_NO_STDLIB -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR)/include -I$(XXH_DIR)

SRCS := src/types.d src/jacobi_eig.d src/whitening.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o wasm_rt.o xxhash.o
	rm -f bench.o wasm_rt.o xxhash.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o wasm_rt.o xxhash.o
