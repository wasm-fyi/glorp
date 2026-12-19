C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm32 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue -Wno-override-module -fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark
SRCS := src/mem.c3 src/types.c3 src/knapsack.c3 src/simplex.c3 src/colgen.c3 src/instances.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -o $(TARGET) llvm/wasm32/*.ll
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
