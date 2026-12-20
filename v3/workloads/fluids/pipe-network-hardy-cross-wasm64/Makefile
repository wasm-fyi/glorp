C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -Os
CFLAGS := --target=wasm64 -Os -mcpu=mvp -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all
SRCS := src/math_util.c3 src/colebrook.c3 src/network.c3 src/hardy_cross.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -o $(TARGET) llvm/wasm64/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
