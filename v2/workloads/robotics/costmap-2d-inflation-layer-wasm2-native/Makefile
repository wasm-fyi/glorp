LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld
WASM_OPT := wasm-opt
SHIM_DIR := ../../../../shared/wasm_shim
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp --release --boundscheck=off -Os
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include
SRCS := src/costmap.d src/inflator.d src/obstacles.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -f bench.o glorp_shim.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o
