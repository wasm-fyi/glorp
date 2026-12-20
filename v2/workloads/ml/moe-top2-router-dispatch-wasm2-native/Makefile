C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -Wno-override-module -fno-builtin -nostdlib -Wl,--strip-debug -Wl,--no-entry -Wl,--export=benchmark
SRCS := src/mem.c3 src/math_mvp.c3 src/tensor.c3 src/router.c3 src/expert.c3 src/moe_layer.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -o $(TARGET) llvm/wasm32/*.ll
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
