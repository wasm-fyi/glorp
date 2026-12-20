C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals -mmultivalue -nostdlib -flto
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/gbuffer.c3 src/hiz.c3 src/ssr.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) -Wno-override-module -c llvm/wasm64/*.ll -o obj/c3main.o
	$(LD) -mwasm64 $(LDFLAGS) obj/c3main.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
