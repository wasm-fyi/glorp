CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
ZLIB_DIR := ../../../../vendor/zlib

COMMON_FLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
                -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=524288u -DZ_SOLO -DSTDC \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(ZLIB_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough -Wno-shift-negative-value

OBJS := obj/glorp_shim.o obj/crc32.o obj/zutil.o obj/stun_codec.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/crc32.o: $(ZLIB_DIR)/crc32.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/zutil.o: $(ZLIB_DIR)/zutil.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/stun_codec.o: src/stun_codec.cpp src/stun_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/stun_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/stun_gc_exn.wasm: src/stun_gc_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/stun_gc_exn.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/stun_gc_exn.wasm env \
		--enable-gc --enable-reference-types --enable-exception-handling \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
