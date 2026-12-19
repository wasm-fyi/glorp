CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/brzozowski.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/brzozowski.o: src/brzozowski.cpp src/regex_ast.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/regex_ast.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -flto -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory -Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all $(OBJS) -o $@

obj/gc_regex.wasm: src/gc_regex.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/gc_regex.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/gc_regex.wasm env \
		--enable-gc --enable-reference-types --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-multivalue -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
