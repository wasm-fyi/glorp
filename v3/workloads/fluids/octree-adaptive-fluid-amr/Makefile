CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -fno-builtin -nostdlib -Wall -Wextra \
                -DGLORP_HEAP_BYTES=25165824u \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXHASH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/octree_mesh.o obj/poisson_solver.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/octree_mesh.o: src/octree_mesh.cpp src/octree_mesh.hpp src/amr_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/poisson_solver.o: src/poisson_solver.cpp src/poisson_solver.hpp src/octree_mesh.hpp src/amr_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/poisson_solver.hpp src/octree_mesh.hpp src/amr_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -flto -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/gc_octree_rt.wasm: src/gc_octree_rt.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/gc_octree_rt.wasm Makefile
	wasm-merge obj/core.wasm main obj/gc_octree_rt.wasm gc_oct \
		--enable-gc --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-extended-const \
		-o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
