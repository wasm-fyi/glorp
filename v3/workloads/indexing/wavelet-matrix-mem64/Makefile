CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm64 -O2 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=16777216u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11 -Wall -Wextra

OBJS := obj/bitvec64.o obj/wavelet_matrix.o obj/main.o obj/glorp_shim.o obj/xxhash.o obj/rt_helpers.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/bitvec64.o: src/bitvec64.cpp src/bitvec64.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/wavelet_matrix.o: src/wavelet_matrix.cpp src/wavelet_matrix.hpp src/bitvec64.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/wavelet_matrix.hpp src/bitvec64.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/rt_helpers.o: src/rt_helpers.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
