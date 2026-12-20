C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all
SRCS := src/types.c3 src/influence.c3 src/hpastar.c3 src/flowfield.c3 src/orca.c3 src/goap.c3 src/btree.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) llvm/wasm64/*.ll -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-sign-ext --enable-reference-types --enable-multivalue --enable-mutable-globals \
		-O3 $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
