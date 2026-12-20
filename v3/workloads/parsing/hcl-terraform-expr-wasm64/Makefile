LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
	-mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+reference-types,+multivalue,+mutable-globals \
	-flto=full --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608 -I$(SHIM_DIR) -I$(SHIM_DIR)/include

SRCS := src/types.d src/lexer.d src/parser.d src/eval.d src/corpus.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c src/glorp64_shim.c -o glorp_shim.o
	$(LD) -mwasm64 --no-entry --export=benchmark --lto-O3 --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o
	rm -f bench.o glorp_shim.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o
