C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O1 --safe=yes
CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals -mmultivalue -nostdlib -flto -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

C3SRCS := src/tables.c3 src/base64.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(C3SRCS) src/simd_b64.c Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(C3SRCS)
	$(CC) $(CFLAGS) -c src/simd_b64.c -o obj/simd_b64.o
	$(CC) $(CFLAGS) -Wno-override-module -c llvm/wasm32/*.ll -o obj/c3main.o
	$(LD) $(LDFLAGS) obj/simd_b64.o obj/c3main.o -o $(TARGET)
	$(WASM_OPT) -O3 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
