C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Os
CFLAGS := --target=wasm32 -Oz -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all
WOPT_FLAGS := --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Oz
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
