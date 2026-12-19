CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11 -Wall -Wextra

OBJS := obj/sa_rev.o obj/lzend.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/sa_rev.o: src/sa_rev.cpp src/lzend.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/lzend.o: src/lzend.cpp src/lzend.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/lzend.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --lto-O3 --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/phrase_mem.wasm: src/phrase_mem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/phrase_mem.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/phrase_mem.wasm env \
		--enable-multimemory --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
