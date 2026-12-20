C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all
SRCS := src/mem.c3 src/lzw.c3 src/gif.c3 src/encoder.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm *.o
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -c llvm/wasm32/*.ll
	$(LD) $(LDFLAGS) *.o -o $(TARGET)
	rm -rf obj llvm *.o

clean:
	rm -rf $(TARGET) obj llvm *.o
