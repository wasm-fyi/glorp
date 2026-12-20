C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O5 -g0
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1024 -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark

SRCS := src/main.c3 src/bitpack.c3 src/pfordelta.c3 src/corpus.c3
SHIM := ../../../../shared/wasm_shim/glorp_shim.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) $(LDFLAGS) llvm/wasm32/*.ll $(SHIM) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm *.o
