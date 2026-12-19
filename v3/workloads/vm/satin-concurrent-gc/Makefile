CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
                -fno-builtin -nostdlib -Wall -Wextra -Werror \
                -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/satb_collector.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/satb_collector.o: src/satb_collector.cpp src/satb_collector.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/satb_collector.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(CXX) --target=wasm32 -nostdlib -Wl,--no-entry -Wl,--export=benchmark \
		-Wl,--export=memory -Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/satb_gc_rt.wasm: src/satb_gc_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/satb_gc_rt.wasm Makefile
	$(WASM_MERGE) obj/cpp_part.wasm env obj/satb_gc_rt.wasm satb_rt \
		--enable-gc --enable-multimemory --enable-reference-types \
		--enable-multivalue --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-mutable-globals -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
