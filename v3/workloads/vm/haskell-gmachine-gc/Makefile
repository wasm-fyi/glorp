CXX := /opt/homebrew/opt/llvm@23/bin/clang++
CC := /opt/homebrew/opt/llvm@23/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/gm_compiler.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/gm_compiler.o: src/gm_compiler.cpp src/gm_compiler.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/gm_compiler.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/gmachine_gc_rt.wasm: src/gmachine_gc_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/gmachine_gc_rt.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/gmachine_gc_rt.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
