LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+simd128 \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
          -DGLORP_HEAP_BYTES=4194304 \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -I../../../../vendor/xxHash

DSRCS := src/isa.d src/predictor.d src/prf_rob.d src/pipeline.d src/programs.d src/main.d
SHIM_C := ../../../../shared/wasm_shim/glorp_shim.c
XXH_C := ../../../../vendor/xxHash/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=rob_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c $(SHIM_C) -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(XXH_C) -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) rob_d.o glorp_shim.o xxhash.o
	rm -f rob_d.o glorp_shim.o xxhash.o

clean:
	rm -f $(TARGET) rob_d.o glorp_shim.o xxhash.o
