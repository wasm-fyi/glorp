C3C := c3c
OPT := /opt/homebrew/opt/llvm/bin/opt
LLC := /opt/homebrew/opt/llvm/bin/llc
WASM_LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
SRCS := src/mem.c3 src/tree.c3 src/segtree.c3 src/hld.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(OPT) -O3 -mtriple=wasm64-unknown-unknown -mcpu=mvp llvm/wasm64/*.ll -o llvm/opt.bc
	$(LLC) -O3 -mtriple=wasm64-unknown-unknown -mcpu=mvp -filetype=obj llvm/opt.bc -o llvm/out.o
	$(WASM_LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144 -o $(TARGET) llvm/out.o
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
