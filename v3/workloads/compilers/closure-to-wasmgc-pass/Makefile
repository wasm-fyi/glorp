CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
                -fno-builtin -nostdlib -Wall -Wextra -Werror \
                -DGLORP_HEAP_BYTES=262144u \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/closure_conv.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/closure_conv.o: src/closure_conv.cpp src/ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -flto -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory -Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all $(OBJS) -o $@

obj/gc_closure_rt.wasm: src/gc_closure_rt.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/gc_closure_rt.wasm Makefile
	wasm-merge obj/core.wasm main obj/gc_closure_rt.wasm gc_clos \
		--enable-gc --enable-reference-types --enable-tail-call --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
