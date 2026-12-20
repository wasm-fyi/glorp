LDC := ldc2
LD := wasm-ld
WASM_OPT := wasm-opt
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/math_util.d src/lbfgsb_types.d src/cauchy.d src/subspace.d src/linesearch.d src/lbfgsb_solver.d src/problems.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
