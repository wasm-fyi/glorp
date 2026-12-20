C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LLVM_LINK := /opt/homebrew/opt/llvm/bin/llvm-link
OPT := /opt/homebrew/opt/llvm/bin/opt
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld

CFLAGS := --target=wasm64 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib -emit-llvm -S
LLCFLAGS := -O3 -mtriple=wasm64-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint -filetype=obj
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/fsm.c3 src/corpus.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(C3C) compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3 $(SRCS)
	$(CC) $(CFLAGS) src/wasm_rt.c -o llvm/wasm64/rt.ll
	$(LLVM_LINK) llvm/wasm64/*.ll -o llvm/wasm64/merged.bc
	$(OPT) -O3 llvm/wasm64/merged.bc -o llvm/wasm64/opt.bc
	$(LLC) $(LLCFLAGS) llvm/wasm64/opt.bc -o llvm/wasm64/all.o
	$(LD) -mwasm64 $(LDFLAGS) llvm/wasm64/all.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
