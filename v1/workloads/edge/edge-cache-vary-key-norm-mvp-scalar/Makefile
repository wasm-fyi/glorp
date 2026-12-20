LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld

DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC \
          \
          --release --boundscheck=off -Os
CFLAGS := --target=wasm32 -Os -mextended-const -nostdlib

SRCS := src/fnv128.d src/url_norm.d src/vary_norm.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm32 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
