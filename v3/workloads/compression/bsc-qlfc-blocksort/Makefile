CXX := /opt/homebrew/opt/llvm@20/bin/clang++
CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

COMMON_FLAGS := --target=wasm32 -O3 -mextended-const -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mmutable-globals \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=2097152u -DBZ_NO_STDIO \
                -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
                -I$(VENDOR_DIR)/bzip2 -I$(VENDOR_DIR)/xxHash

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter

OBJS := obj/qlfc.o obj/main.o obj/blocksort.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/qlfc.o: src/qlfc.cpp src/qlfc.hpp src/range_coder.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/qlfc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/blocksort.o: $(VENDOR_DIR)/bzip2/blocksort.c | obj
	$(CC) $(CFLAGS) -Wno-unused-but-set-variable -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/qlfc_const.wasm: src/qlfc_const.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/qlfc_const.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/qlfc_const.wasm env \
		--enable-extended-const --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		-o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
