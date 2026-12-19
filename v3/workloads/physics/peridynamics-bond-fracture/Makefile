LDC := ldc2
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -O3 --release --boundscheck=off \
          -mattr=+simd128,+relaxed-simd,+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const

SRCS := src/types.d src/horizon.d src/solver.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o
