C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3
CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -Wno-override-module -nostdlib -DGLORP_HEAP_BYTES=65536u -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/graph.c3 src/acl_push.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c llvm/wasm64/*.ll -o obj/c3main.o
	$(LD) -mwasm64 $(LDFLAGS) obj/glorp_shim.o obj/c3main.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
