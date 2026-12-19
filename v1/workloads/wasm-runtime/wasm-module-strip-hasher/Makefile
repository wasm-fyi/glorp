CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/sha256.o obj/strip_hasher.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sha256.o: src/sha256.c src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/strip_hasher.o: src/strip_hasher.c src/strip_hasher.h src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/strip_hasher.h src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
