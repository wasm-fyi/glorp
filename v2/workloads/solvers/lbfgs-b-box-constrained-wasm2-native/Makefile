LDC := ldc2
LD := wasm-ld
WASM_OPT := wasm-opt
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/math_util.d src/lbfgsb_types.d src/cauchy.d src/subspace.d src/linesearch.d src/lbfgsb_solver.d src/problems.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
