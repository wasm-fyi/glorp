C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3
CFLAGS := --target=wasm32 -O3 -fno-lto \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -Wno-override-module -nostdlib
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

C3SRCS := src/bytecode.c3 src/state.c3 src/story.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(C3SRCS) Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(C3SRCS)
	$(CC) $(CFLAGS) -c ../../../../shared/wasm_shim/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c llvm/wasm32/*.ll -o obj/c3main.o
	$(LD) $(LDFLAGS) obj/glorp_shim.o obj/c3main.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
