C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -Os
CLANGFLAGS := --target=wasm64 -Os -mbulk-memory -mmultivalue -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all
SRCS := src/math.c3 src/arm_model.c3 src/dynamics.c3 src/controller.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CLANGFLAGS) -o $(TARGET) llvm/wasm64/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
