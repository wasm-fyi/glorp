C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals -mmultivalue -nostdlib -flto -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

C3SRCS := src/lut.c3 src/vbyte.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(C3SRCS) src/simd_vbyte.c Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(C3SRCS)
	$(CC) $(CFLAGS) -c src/simd_vbyte.c -o obj/simd_vbyte.o
	$(CC) $(CFLAGS) -Wno-override-module -c llvm/wasm64/*.ll -o obj/c3main.o
	$(LD) -mwasm64 $(LDFLAGS) obj/simd_vbyte.o obj/c3main.o -o $(TARGET)
	$(WASM_OPT) --enable-memory64 -O3 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
