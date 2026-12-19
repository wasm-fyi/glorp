CC := /opt/homebrew/opt/llvm@18/bin/clang
CXX := /opt/homebrew/opt/llvm@18/bin/clang++
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM -DXXH_NO_XXH3 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CFLAGS := $(COMMON) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror

OBJS := obj/glorp_shim.o obj/xxhash.o obj/kuznyechik.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kuznyechik.o: src/kuznyechik.cpp src/kuznyechik.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/kuznyechik.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/kuz_multimem.wasm: src/kuz_multimem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/kuz_multimem.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm env obj/kuz_multimem.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
