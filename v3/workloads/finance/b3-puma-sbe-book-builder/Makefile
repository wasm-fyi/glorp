CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mextended-const -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/sbe_codec.o obj/order_book.o obj/gap_recovery.o obj/feed_gen.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sbe_codec.o: src/sbe_codec.cpp src/sbe_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/order_book.o: src/order_book.cpp src/order_book.hpp src/sbe_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/gap_recovery.o: src/gap_recovery.cpp src/gap_recovery.hpp src/order_book.hpp src/sbe_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/feed_gen.o: src/feed_gen.cpp src/feed_gen.hpp src/sbe_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/gap_recovery.hpp src/feed_gen.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/dual_mem_bh.wasm: src/dual_mem_bh.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/dual_mem_bh.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/dual_mem_bh.wasm env \
		--enable-multimemory --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-reference-types --enable-mutable-globals -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
