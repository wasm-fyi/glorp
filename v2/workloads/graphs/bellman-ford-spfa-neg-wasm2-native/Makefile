C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
OPT := /opt/homebrew/opt/llvm/bin/opt
LLC := /opt/homebrew/opt/llvm/bin/llc
WASM_LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4096 -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
SRCS := src/graph.c3 src/spfa.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(OPT) -O3 -mtriple=wasm32-unknown-unknown -mcpu=mvp llvm/wasm32/*.ll -o llvm/opt.bc
	$(LLC) -O3 -mtriple=wasm32-unknown-unknown -mcpu=mvp -filetype=obj llvm/opt.bc -o llvm/out.o
	$(CC) $(CFLAGS) -c ../../../../shared/wasm_shim/glorp_shim.c -o llvm/shim.o
	$(WASM_LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) llvm/out.o llvm/shim.o
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
