C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O1 --safe=yes
CFLAGS := --target=wasm64 -O2 -mcpu=mvp -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export-dynamic -Wl,--strip-all
SRCS := src/main.c3 src/fibcode.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(C3C) compile-only $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) -o $(TARGET) llvm/wasm64/*.ll
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
