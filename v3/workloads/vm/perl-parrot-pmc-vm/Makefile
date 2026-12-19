CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -Oz -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/pir_compiler.o obj/parrot_vm.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/pir_compiler.o: src/pir_compiler.cpp src/parrot.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/parrot_vm.o: src/parrot_vm.cpp src/parrot.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/parrot.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/parrot_gc_pmc.wasm: src/parrot_gc_pmc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/parrot_gc_pmc.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-multivalue --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		obj/cpp_part.wasm env obj/parrot_gc_pmc.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
