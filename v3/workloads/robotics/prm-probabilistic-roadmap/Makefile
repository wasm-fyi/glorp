CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -mmultivalue -mreference-types -mmutable-globals \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/cspace.o obj/prm.o obj/astar.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cspace.o: src/cspace.cpp src/cspace.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/prm.o: src/prm.cpp src/prm.hpp src/cspace.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/astar.o: src/astar.cpp src/prm.hpp src/cspace.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/prm.hpp src/cspace.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -flto -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all $(OBJS) -o $@

obj/gc_roadmap.wasm: src/gc_roadmap.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/gc_roadmap.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/gc_roadmap.wasm env \
		--enable-gc --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals --enable-extended-const -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
