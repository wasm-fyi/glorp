CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
MESHOPT_DIR := ../../../../vendor/meshoptimizer/src

COMMON := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(MESHOPT_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
	obj/allocator.o obj/vcacheoptimizer.o obj/vfetchoptimizer.o \
	obj/mesh_gen.o obj/stvk_fem.o obj/main.o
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

obj/allocator.o: $(MESHOPT_DIR)/allocator.cpp | obj
	$(CXX) $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/vcacheoptimizer.o: $(MESHOPT_DIR)/vcacheoptimizer.cpp | obj
	$(CXX) $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/vfetchoptimizer.o: $(MESHOPT_DIR)/vfetchoptimizer.cpp | obj
	$(CXX) $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/mesh_gen.o: src/mesh_gen.cpp src/stvk.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/stvk_fem.o: src/stvk_fem.cpp src/stvk.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/stvk.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/stvk_bank.wasm: src/stvk_bank.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/stvk_bank.wasm
	$(WASM_MERGE) obj/core.wasm env obj/stvk_bank.wasm env \
		--enable-memory64 --enable-multimemory --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-mutable-globals -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
