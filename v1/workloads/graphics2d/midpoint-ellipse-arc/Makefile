DC := ldc2
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mcpu=mvp -Os -release -boundscheck=off
LD := wasm-ld
WASM_OPT := wasm-opt
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/raster.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) $(LDFLAGS) -o $(TARGET) bench.o
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -f bench.o

clean:
	rm -f bench.o $(TARGET)
