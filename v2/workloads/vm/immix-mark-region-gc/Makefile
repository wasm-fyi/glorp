C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -Os
CFLAGS := --target=wasm32 -Os -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -Wno-override-module -nostdlib -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all --lto-O3

C3SRCS := src/types.c3 src/remset.c3 src/gc.c3 src/mutator.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(C3SRCS) src/line_simd.c Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(C3SRCS)
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c src/line_simd.c -o obj/line_simd.o
	$(CC) $(CFLAGS) -c ../../../../shared/wasm_shim/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c llvm/wasm32/*.ll -o obj/c3main.o
	$(LD) $(LDFLAGS) obj/line_simd.o obj/glorp_shim.o obj/c3main.o -o $(TARGET)
	$(WASM_OPT) -Os --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
