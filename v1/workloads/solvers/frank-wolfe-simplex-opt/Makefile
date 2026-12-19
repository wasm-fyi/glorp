LDC := ldc2
LD := wasm-ld
WASM_OPT := wasm-opt
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/lmo_hungarian.d src/fw_simplex.d src/fw_birkhoff.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
