C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Os
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark
SRCS := src/mem.c3 src/ir.c3 src/rules.c3 src/machine.c3 src/burs.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -o $(TARGET) llvm/wasm32/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
