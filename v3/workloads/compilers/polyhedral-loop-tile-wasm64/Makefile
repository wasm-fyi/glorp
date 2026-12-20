C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -Wno-override-module -nostdlib
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,-z,stack-size=262144 -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

SRCS := src/mem.c3 src/polyhedron.c3 src/fm_project.c3 src/dependence.c3 src/codegen.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) $(LDFLAGS) llvm/wasm64/*.ll -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
