LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+multimemory,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mmultimemory \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
          -I../../../../shared/wasm_shim/include -I../../../../vendor/xxHash

DSRCS := src/math_det.d src/eos.d src/weno5.d src/chemistry.d src/solver.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/simd_kernels.c src/soot_foil_mem.wat Makefile
	$(LDC) $(DFLAGS) -c -of=det_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/simd_kernels.c -o simd_kernels.o
	$(LD) -mwasm64 --no-entry --export=benchmark --allow-undefined --strip-all \
		-z stack-size=524288 -o det_main.wasm det_d.o simd_kernels.o
	wasm-tools parse src/soot_foil_mem.wat -o soot_foil_mem.wasm
	wasm-merge det_main.wasm main soot_foil_mem.wasm env --all-features -o $(TARGET)
	rm -f det_d.o simd_kernels.o det_main.wasm soot_foil_mem.wasm
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) det_d.o simd_kernels.o det_main.wasm soot_foil_mem.wasm
