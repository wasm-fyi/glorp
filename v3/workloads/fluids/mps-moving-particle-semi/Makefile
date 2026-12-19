LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
          -I../../../../shared/wasm_shim/include -I../../../../vendor/xxHash

DSRCS := src/mps_types.d src/mps_kernel.d src/mps_poisson.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/mps_simd.c src/mps_branch.wat Makefile
	$(LDC) $(DFLAGS) -c -of=mps_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/mps_simd.c -o mps_simd.o
	$(LD) -mwasm64 --no-entry --export=benchmark --allow-undefined --strip-all \
		-z stack-size=262144 -o mps_core.wasm mps_d.o mps_simd.o
	wasm-tools parse src/mps_branch.wat -o mps_branch.wasm
	wasm-merge mps_core.wasm main mps_branch.wasm env --all-features -o $(TARGET)
	rm -f mps_d.o mps_simd.o mps_core.wasm mps_branch.wasm
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) mps_d.o mps_simd.o mps_core.wasm mps_branch.wasm
