C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Os
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Oz -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all
WOPT_FLAGS := --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -Oz
SRCS := src/mem.c3 src/grammar.c3 src/chart.c3 src/earley.c3 src/suite.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -o $(TARGET) llvm/wasm32/*.ll
	$(WASM_OPT) $(WOPT_FLAGS) $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
