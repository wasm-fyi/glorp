LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+extended-const \
          --release --boundscheck=off -O2
CFLAGS := --target=wasm64 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib

SRCS := src/arena.d src/bloom.d src/skiplist.d src/sstable.d src/compactor.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
