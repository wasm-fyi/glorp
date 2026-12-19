CC  := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR   := ../../../../shared/wasm_shim
LZ4_DIR    := ../../../../vendor/lz4/lib
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -mextended-const -msign-ext -mnontrapping-fptoint -nostdlib \
                -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(LZ4_DIR) -I$(XXHASH_DIR) \
                -DGLORP_HEAP_BYTES=25165824u

CFLAGS   := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS  := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

C_OBJS   := glorp_shim.o glorp_math_fmt.o lz4.o xxhash.o
CXX_OBJS := part_codec.o part_merge.o query_exec.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

lz4.o: $(LZ4_DIR)/lz4.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: $(XXHASH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -DXXH_NO_STREAM -DXXH_NO_XXH3 -c $< -o $@

part_codec.o: src/part_codec.cpp src/mergetree.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

part_merge.o: src/part_merge.cpp src/mergetree.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

query_exec.o: src/query_exec.cpp src/mergetree.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/mergetree.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

out.wasm: $(C_OBJS) $(CXX_OBJS)
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(C_OBJS) $(CXX_OBJS) -o $@
	rm -f $(C_OBJS) $(CXX_OBJS)

clean:
	rm -f $(C_OBJS) $(CXX_OBJS) out.wasm
