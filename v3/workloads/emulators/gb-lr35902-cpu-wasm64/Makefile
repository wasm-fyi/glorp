DC := ldc2
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp -O3 -release -boundscheck=off
CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib
LD := /opt/homebrew/bin/wasm-ld
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/main.d src/cpu.d src/memory.d src/opcodes.d src/cb_opcodes.d src/rom_suite.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) -mwasm64 $(LDFLAGS) -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o

clean:
	rm -f bench.o wasm_rt.o $(TARGET)
