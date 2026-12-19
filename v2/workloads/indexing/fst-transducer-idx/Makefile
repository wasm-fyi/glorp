C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all
SRCS := src/fst.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -Wno-override-module -o $(TARGET) llvm/wasm32/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
