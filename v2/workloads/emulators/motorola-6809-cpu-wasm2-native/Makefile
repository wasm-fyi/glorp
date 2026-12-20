C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib
LLCFLAGS := -O3 -mtriple=wasm32-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint -filetype=obj
LDFLAGS := --no-entry --export=benchmark --strip-all

SRCS := src/main.c3 src/cpu6809.c3 src/addr6809.c3 src/exec6809.c3 src/prog6809.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(C3C) compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3 $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm32/*.ll -o c3.o
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o rt.o
	$(LD) $(LDFLAGS) c3.o rt.o -o $(TARGET)
	rm -rf obj llvm c3.o rt.o

clean:
	rm -rf obj llvm c3.o rt.o $(TARGET)
