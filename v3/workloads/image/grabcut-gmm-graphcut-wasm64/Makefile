LDC := ldc2
LD  := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC --release --boundscheck=off -O3 \
          -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types,+mutable-globals
SRCS := src/types.d src/gmm.d src/graphcut.d src/scene.d src/grabcut.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
