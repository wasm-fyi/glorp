CC  := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
                -mextended-const -msign-ext -mnontrapping-fptoint -nostdlib \
                -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
                -DGLORP_HEAP_BYTES=8388608

CFLAGS   := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS  := -Wl,--no-entry -Wl,--export-dynamic

C_OBJS   := glorp_shim.o xxhash.o
CXX_OBJS := vector_slab.o vamana.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: $(XXHASH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -DXXH_NO_STREAM -DXXH_NO_XXH3 -c $< -o $@

vector_slab.o: src/vector_slab.cpp src/vector_slab.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

vamana.o: src/vamana.cpp src/vamana.hpp src/vector_slab.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/vamana.hpp src/vector_slab.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

out.wasm: $(C_OBJS) $(CXX_OBJS)
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(C_OBJS) $(CXX_OBJS) -o $@
	rm -f $(C_OBJS) $(CXX_OBJS)

clean:
	rm -f $(C_OBJS) $(CXX_OBJS) out.wasm
