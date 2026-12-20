C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm64 -O3 -flto -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -Wno-override-module -nostdlib
LDFLAGS := -Xlinker --strip-debug -Xlinker --no-entry -Xlinker --export=benchmark -Xlinker -mllvm -Xlinker -mcpu=mvp -Xlinker -mllvm -Xlinker -mattr=-bulk-memory,-sign-ext,-nontrapping-fptoint

SRCS := src/main.c3 src/bwt.c3 src/sais.c3 src/corpus.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(C3C) compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3 $(SRCS)
	$(CC) $(CFLAGS) $(LDFLAGS) llvm/wasm64/*.ll src/wasm_rt.c -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
