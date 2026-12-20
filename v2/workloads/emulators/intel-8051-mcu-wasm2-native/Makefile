C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -Wno-override-module -nostdlib
LDFLAGS := --no-entry --export=benchmark --strip-all

SRCS := src/main.c3 src/mcs51.c3 src/decoder.c3 src/firmware.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(C3C) compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3 $(SRCS)
	$(CC) $(CFLAGS) -c llvm/wasm32/*.ll -o obj/c3_mod.o
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o obj/wasm_rt.o
	$(LD) $(LDFLAGS) obj/c3_mod.o obj/wasm_rt.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
