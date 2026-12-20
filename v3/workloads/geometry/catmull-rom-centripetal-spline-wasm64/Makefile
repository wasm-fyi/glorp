LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
SHIM_DIR := ../../../../shared/wasm_shim
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -Os
CFLAGS := --target=wasm64 -Os -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wno-unused-parameter
SRCS := src/spline.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o shim.o
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o shim.o
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -f bench.o shim.o

clean:
	rm -f $(TARGET) bench.o shim.o
