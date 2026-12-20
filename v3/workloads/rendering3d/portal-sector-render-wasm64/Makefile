C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -fno-builtin -nostdlib -Wl,--strip-debug -Wl,--no-entry -Wl,--export=benchmark
SRCS := src/mem.c3 src/math3d.c3 src/sector.c3 src/renderer.c3 src/main.c3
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
