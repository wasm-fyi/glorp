LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+tail-call \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib -Wall -Wextra

SRCS := src/blake2b.d src/argon2_core.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o

clean:
	rm -f $(TARGET) bench.o wasm_rt.o
