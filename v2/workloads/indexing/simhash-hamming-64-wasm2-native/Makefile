C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Os
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all
SRCS := src/mem.c3 src/simhash.c3 src/pigeonhole.c3 src/main.c3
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
