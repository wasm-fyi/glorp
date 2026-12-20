CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -O2 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=4194304 \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/index.o obj/scorer.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-sign-compare -c $< -o $@

obj/index.o: src/index.c src/index.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/scorer.o: src/scorer.c src/scorer.h src/index.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/index.h src/scorer.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
