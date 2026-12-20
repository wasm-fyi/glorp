C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm64 -Os -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib
LLCFLAGS := -O2 -mtriple=wasm64-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint -filetype=obj
LDFLAGS := --no-entry --export=benchmark --strip-all

SRCS := src/main.c3 src/pdp8.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(C3C) compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -Os $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/*.ll -o c3.o
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o rt.o
	$(LD) -mwasm64 $(LDFLAGS) c3.o rt.o -o $(TARGET)
	rm -rf obj llvm c3.o rt.o

clean:
	rm -rf obj llvm c3.o rt.o $(TARGET)
