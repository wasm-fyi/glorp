LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld
WASM_OPT := wasm-opt
SHIM_DIR := ../../../../shared/wasm_shim
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -mno-mutable-globals -mno-multivalue -mno-reference-types -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include
SRCS := src/energy.d src/seam.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o shim.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o shim.o
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o shim.o

clean:
	rm -f $(TARGET) bench.o shim.o
