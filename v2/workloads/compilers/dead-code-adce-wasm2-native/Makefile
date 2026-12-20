C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp -fno-builtin -Wno-override-module -nostdlib
LDFLAGS := -Xlinker --strip-debug -Xlinker --no-entry -Xlinker --export=benchmark -Xlinker -mllvm -Xlinker -mcpu=mvp -Xlinker -mllvm -Xlinker -mattr=-bulk-memory,-sign-ext,-nontrapping-fptoint

SRCS := src/ir.c3 src/postdom.c3 src/adce.c3 src/corpus.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	rm -rf obj llvm
	$(C3C) compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --safe=yes --panic-msg=no -O1 --emit-llvm $(SRCS)
	$(CC) $(CFLAGS) $(LDFLAGS) llvm/wasm32/*.ll src/wasm_rt.c -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
